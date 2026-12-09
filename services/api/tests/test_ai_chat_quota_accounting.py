"""One chat is one request against the traveler's allowance, and "busy" means busy.

Production tries three Gemini models before Groq. These tests use that order to check
that falling through the chain neither uses up the traveler's per-minute and daily
allowance nor turns a model that is simply broken into "Lakbay AI is busy".
"""

import json

import pytest

from app.core.config import get_settings
from app.integrations.groq.client import _groq_model_limiter, get_groq_client
from app.integrations.groq.errors import GroqClientError, GroqRateLimitError
from app.integrations.groq.schemas import GroqChatCompletion
from tests.test_phase5_ai_itineraries import configure_ai, user_headers

GEMINI = ["gemini-a", "gemini-b", "gemini-c"]


@pytest.fixture(autouse=True)
def clear_limiter():
    _groq_model_limiter.clear()
    yield
    _groq_model_limiter.clear()


@pytest.fixture
def production_chain(monkeypatch):
    configure_ai(monkeypatch)
    monkeypatch.setenv("FALLBACK_LLM_API_KEY", "key")
    monkeypatch.setenv("FALLBACK_LLM_MODEL", ",".join(GEMINI))
    monkeypatch.setenv("FALLBACK_LLM_PRIMARY_FOR_CHAT", "true")
    get_settings.cache_clear()


class ScriptedModels:
    """Answers per model: "busy" raises a rate limit, "broken" another provider error."""

    def __init__(self, behaviour: dict[str, str]) -> None:
        self.behaviour = behaviour
        self.calls: list[str] = []

    async def create_chat_completion(self, *, model, messages, **_):
        self.calls.append(model)
        outcome = self.behaviour.get(model, "ok")
        if outcome == "busy":
            raise GroqRateLimitError("Rate limit reached.", retry_after_seconds=30)
        if outcome == "broken":
            raise GroqClientError("Model not found.")
        return GroqChatCompletion(
            content=json.dumps({
                "chat_response": f"Answer from {model}.",
                "state_updates": {},
                "intent": "logistics",
                "suggested_replies": [],
            }),
            model=model, prompt_tokens=1, completion_tokens=1, total_tokens=2,
        )


def _guest_chat(client, ip="203.0.113.5"):
    return client.post(
        "/api/v1/ai/chat/guest",
        headers={"X-Forwarded-For": ip},
        json={
            "message": "How do I get to Samal?",
            "use_rag": False,
            "planning_state": {"origin": {"label": "Davao City"}},
        },
    )


def _use(client, models: ScriptedModels) -> ScriptedModels:
    client.app.dependency_overrides[get_groq_client] = lambda: models
    return models


def test_a_chat_through_the_whole_chain_uses_one_per_minute_slot(
    client, monkeypatch, production_chain
):
    monkeypatch.setenv("GUEST_AI_REQUESTS_PER_MINUTE", "2")
    get_settings.cache_clear()
    models = _use(client, ScriptedModels({name: "busy" for name in GEMINI}))

    first = _guest_chat(client)
    assert first.status_code == 200, first.text
    assert models.calls == [*GEMINI, "default-model"]
    assert _guest_chat(client).status_code == 200
    limited = _guest_chat(client)
    assert limited.status_code == 429
    assert limited.json()["error"]["code"] == "ai_guest_rate_limit_exceeded"


def test_a_chat_through_the_whole_chain_uses_one_daily_slot(
    client, monkeypatch, production_chain
):
    monkeypatch.setenv("GUEST_AI_REQUESTS_PER_DAY", "1")
    get_settings.cache_clear()
    _use(client, ScriptedModels({name: "busy" for name in GEMINI}))

    assert _guest_chat(client).status_code == 200
    capped = _guest_chat(client)
    assert capped.status_code == 429
    assert capped.json()["error"]["code"] == "ai_guest_daily_limit_exceeded"


def test_a_signed_in_chat_uses_one_slot_too(client, monkeypatch, production_chain):
    monkeypatch.setenv("GROQ_USER_REQUESTS_PER_MINUTE", "1")
    get_settings.cache_clear()
    _use(client, ScriptedModels({name: "busy" for name in GEMINI}))
    headers = user_headers(client)

    body = {"message": "How do I get to Samal?", "use_rag": False}
    assert client.post("/api/v1/ai/chat", headers=headers, json=body).status_code == 200
    limited = client.post("/api/v1/ai/chat", headers=headers, json=body)
    assert limited.json()["error"]["code"] == "ai_user_rate_limit_exceeded"


def test_a_broken_last_model_is_not_reported_as_busy(client, production_chain):
    _use(client, ScriptedModels({
        **{name: "busy" for name in GEMINI},
        "default-model": "broken",
        "fallback-model": "broken",
    }))

    response = _guest_chat(client)

    assert response.status_code == 502
    assert response.json()["error"]["code"] == "ai_chat_failed"


def test_busy_when_the_models_really_are_busy(client, production_chain):
    _use(client, ScriptedModels({
        name: "busy" for name in [*GEMINI, "default-model", "fallback-model"]
    }))

    response = _guest_chat(client)

    assert response.status_code == 429
    assert response.json()["error"]["code"] == "groq_rate_limit_exceeded"
    assert response.headers["Retry-After"] == "30"


def test_a_trip_draft_with_a_broken_last_model_is_not_reported_as_busy(
    client, monkeypatch
):
    configure_ai(monkeypatch)
    _use(client, ScriptedModels({"default-model": "busy", "fallback-model": "broken"}))

    response = client.post(
        "/api/v1/ai/trip-draft",
        headers={"X-Forwarded-For": "203.0.113.5"},
        json={"message": "Two days in Samal"},
    )

    assert response.status_code == 502
    assert response.json()["error"]["code"] == "ai_trip_draft_failed"


def test_an_itinerary_through_the_chain_uses_one_slot(client, monkeypatch):
    from tests.test_phase5_ai_itineraries import (
        create_destination,
        itinerary_request,
        valid_ai_response,
    )

    configure_ai(monkeypatch)
    monkeypatch.setenv("FALLBACK_LLM_API_KEY", "key")
    monkeypatch.setenv("FALLBACK_LLM_MODEL", "gemini-flash")
    get_settings.cache_clear()
    destination = create_destination(client)
    headers = user_headers(client)
    monkeypatch.setenv("GROQ_USER_REQUESTS_PER_MINUTE", "1")
    get_settings.cache_clear()
    answer = valid_ai_response(destination_id=destination["destination_id"])

    class BusyThenAnswer(ScriptedModels):
        async def create_chat_completion(self, *, model, messages, **_):
            self.calls.append(model)
            if model == "quality-model":
                raise GroqRateLimitError("Rate limit reached.", retry_after_seconds=30)
            return GroqChatCompletion(
                content=answer, model=model,
                prompt_tokens=1, completion_tokens=1, total_tokens=2,
            )

    models = _use(client, BusyThenAnswer({}))
    request = itinerary_request(destination["destination_id"])

    first = client.post("/api/v1/ai/itineraries/generate", headers=headers, json=request)
    assert first.status_code == 200, first.text
    assert models.calls == ["quality-model", "gemini-flash"]
    limited = client.post("/api/v1/ai/itineraries/generate", headers=headers, json=request)
    assert limited.json()["error"]["code"] == "ai_user_rate_limit_exceeded"
