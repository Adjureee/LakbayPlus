import asyncio

import httpx
import pytest

from app.core.config import Settings, get_settings
from app.integrations.groq.client import GroqClient, _groq_model_limiter
from app.integrations.groq.errors import GroqRateLimitError
from app.integrations.groq.model_selector import select_fallback_model, select_fallback_models
from app.integrations.groq.client import get_groq_client
from app.integrations.groq.schemas import GroqChatCompletion
from tests.test_phase5_ai_itineraries import configure_ai, user_headers


@pytest.fixture(autouse=True)
def clear_limiter():
    _groq_model_limiter.clear()
    yield
    _groq_model_limiter.clear()


class RateLimitedThenOkClient:
    """Primary (groq) provider is rate limited; the fallback provider answers."""

    def __init__(self, *, fallback_fails: bool = False) -> None:
        self.calls: list[dict] = []
        self.fallback_fails = fallback_fails

    async def create_chat_completion(
        self,
        *,
        model,
        messages,
        response_format=None,
        provider="groq",
        temperature=None,
        max_tokens=None,
        max_rate_limit_wait_seconds=None,
    ):
        self.calls.append({"model": model, "provider": provider})
        if provider == "groq" or self.fallback_fails:
            raise GroqRateLimitError("Groq rate limit reached.", retry_after_seconds=30)
        return GroqChatCompletion(
            content="Fallback answer.", model=model,
            prompt_tokens=1, completion_tokens=1, total_tokens=2,
        )


def test_fallback_chain_order_is_groq_second_model_then_each_gemini_model():
    settings = Settings(
        _env_file=None,
        groq_model_fallback="qwen-model",
        fallback_llm_api_key="key",
        fallback_llm_model="gemini-a, gemini-b , gemini-a",
    )
    chain = select_fallback_models(settings=settings, primary_model_id="primary")
    assert [(item.provider, item.model_id) for item in chain] == [
        ("groq", "qwen-model"),
        ("fallback_llm", "gemini-a"),
        ("fallback_llm", "gemini-b"),
    ]
    assert all(item.fallback_used for item in chain)


def test_fallback_chain_skips_groq_model_equal_to_primary():
    settings = Settings(_env_file=None, groq_model_fallback="primary")
    assert select_fallback_models(settings=settings, primary_model_id="primary") == []
    assert select_fallback_model(settings=settings, primary_model_id="primary") is None


def test_fallback_chain_needs_both_key_and_model_for_second_provider():
    settings = Settings(_env_file=None, fallback_llm_model="gemini-a")
    assert select_fallback_models(settings=settings, primary_model_id="primary") == []


def test_chat_uses_fallback_provider_when_primary_is_rate_limited(client, monkeypatch):
    configure_ai(monkeypatch)
    monkeypatch.setenv("FALLBACK_LLM_API_KEY", "key")
    monkeypatch.setenv("FALLBACK_LLM_MODEL", "gemini-flash")
    get_settings.cache_clear()
    fake = RateLimitedThenOkClient()
    client.app.dependency_overrides[get_groq_client] = lambda: fake

    response = client.post(
        "/api/v1/ai/chat", headers=user_headers(client), json={"message": "hi"},
    )

    assert response.status_code == 200
    assert response.json()["chat_response"] == "Fallback answer."
    assert [call["provider"] for call in fake.calls] == ["groq", "groq", "fallback_llm"]


def test_chat_returns_429_when_every_provider_is_rate_limited(client, monkeypatch):
    configure_ai(monkeypatch)
    monkeypatch.setenv("FALLBACK_LLM_API_KEY", "key")
    monkeypatch.setenv("FALLBACK_LLM_MODEL", "gemini-flash")
    get_settings.cache_clear()
    fake = RateLimitedThenOkClient(fallback_fails=True)
    client.app.dependency_overrides[get_groq_client] = lambda: fake

    response = client.post(
        "/api/v1/ai/chat", headers=user_headers(client), json={"message": "hi"},
    )

    assert response.status_code == 429
    assert response.json()["error"]["code"] == "groq_rate_limit_exceeded"
    assert len(fake.calls) == 3


def _mock_transport(monkeypatch, handler):
    transport = httpx.MockTransport(handler)
    real_client = httpx.AsyncClient
    monkeypatch.setattr(
        "app.integrations.groq.client.httpx.AsyncClient",
        lambda **kwargs: real_client(transport=transport, **kwargs),
    )


def test_fallback_provider_uses_its_own_key_url_and_bucket(monkeypatch):
    seen = []

    def handler(request):
        seen.append(request)
        return httpx.Response(200, json={"choices": [{"message": {"content": "OK"}}]})

    _mock_transport(monkeypatch, handler)
    settings = Settings(
        _env_file=None,
        groq_api_key="groq-key",
        groq_model_requests_per_minute=1,
        fallback_llm_api_key="fallback-key",
        fallback_llm_base_url="https://fallback.example/v1",
        groq_max_retries=0,
    )
    client = GroqClient(settings)

    asyncio.run(client.create_chat_completion(model="m", messages=[]))
    # Same model name on the other provider must not share the exhausted Groq bucket.
    asyncio.run(client.create_chat_completion(model="m", messages=[], provider="fallback_llm"))

    assert seen[0].headers["authorization"] == "Bearer groq-key"
    assert seen[1].headers["authorization"] == "Bearer fallback-key"
    assert str(seen[1].url) == "https://fallback.example/v1/chat/completions"


def test_short_rate_limit_wait_is_retried(monkeypatch):
    responses = [
        httpx.Response(429, headers={"retry-after": "1"}),
        httpx.Response(200, json={"choices": [{"message": {"content": "OK"}}]}),
    ]
    _mock_transport(monkeypatch, lambda request: responses.pop(0))
    slept = []

    async def fake_sleep(seconds):
        slept.append(seconds)

    monkeypatch.setattr("app.integrations.groq.client.asyncio.sleep", fake_sleep)
    settings = Settings(_env_file=None, groq_api_key="key", groq_max_retries=1)

    result = asyncio.run(GroqClient(settings).create_chat_completion(model="m", messages=[]))

    assert result.content == "OK"
    assert slept == [1]


def test_daily_user_cap_counts_requests_not_fallback_attempts():
    from app.core.exceptions import LakbayAPIError
    from app.features.ai.service import _ai_user_limiter, _reserve_user_ai_call

    _ai_user_limiter.clear()
    settings = Settings(_env_file=None, groq_user_requests_per_day=2)
    _reserve_user_ai_call(7, settings)
    # A fallback attempt for the same request must not use the daily allowance.
    _reserve_user_ai_call(7, settings, count_daily=False)
    _reserve_user_ai_call(7, settings)
    with pytest.raises(LakbayAPIError) as error:
        _reserve_user_ai_call(7, settings)
    assert error.value.code == "ai_user_daily_limit_exceeded"
    assert error.value.status_code == 429
    _ai_user_limiter.clear()


def test_chat_prompt_keeps_recent_history_and_compact_json():
    import json as jsonlib

    from app.features.ai.schemas import AIChatMessage, AIChatRequest
    from app.integrations.groq.prompts import (
        CHAT_HISTORY_MESSAGE_CHARS,
        CHAT_HISTORY_MESSAGES,
        build_chat_messages,
    )

    history = [
        AIChatMessage(role="user" if i % 2 == 0 else "assistant", content=f"m{i}" + "x" * 1900)
        for i in range(12)
    ]
    messages = build_chat_messages(
        request=AIChatRequest(message="hello", history=history),
    )

    history_messages = messages[1:-1]
    assert len(history_messages) == CHAT_HISTORY_MESSAGES
    assert history_messages[0]["content"].startswith("m0")  # all 12 kept
    assert all(len(m["content"]) <= CHAT_HISTORY_MESSAGE_CHARS for m in history_messages)
    last = messages[-1]["content"]
    assert ", " not in last and ": " not in last  # compact separators
    assert jsonlib.loads(last)["message"] == "hello"


def test_chat_logs_stage_timings_without_user_content(client, monkeypatch, caplog):
    import logging

    from tests.test_phase5_ai_itineraries import FakeGroqClient

    configure_ai(monkeypatch)
    fake = FakeGroqClient(["Hello there."])
    client.app.dependency_overrides[get_groq_client] = lambda: fake

    with caplog.at_level(logging.INFO, logger="app.ai.timing"):
        response = client.post(
            "/api/v1/ai/chat",
            headers=user_headers(client),
            json={"message": "secret-trip-message"},
        )

    assert response.status_code == 200
    lines = [r.getMessage() for r in caplog.records if r.name == "app.ai.timing"]
    stages = {line.split("stage=")[1].split()[0] for line in lines}
    assert {"retrieval", "model", "chat_total"} <= stages
    assert all("ms=" in line for line in lines)
    assert not any("secret-trip-message" in line for line in lines)


def test_groq_fallback_model_is_chat_only_for_itineraries_by_default():
    base = dict(
        _env_file=None,
        groq_model_fallback="qwen-model",
        fallback_llm_api_key="key",
        fallback_llm_model="gemini-a",
    )
    chat = select_fallback_models(settings=Settings(**base), primary_model_id="primary")
    itinerary = select_fallback_models(
        settings=Settings(**base), primary_model_id="primary", for_itinerary=True
    )
    opted_in = select_fallback_models(
        settings=Settings(**base, groq_fallback_for_itineraries=True),
        primary_model_id="primary",
        for_itinerary=True,
    )
    assert [item.model_id for item in chat] == ["qwen-model", "gemini-a"]
    assert [item.model_id for item in itinerary] == ["gemini-a"]
    assert [item.model_id for item in opted_in] == ["qwen-model", "gemini-a"]


def test_itinerary_skips_groq_fallback_and_uses_second_provider(client, monkeypatch):
    from tests.test_phase5_ai_itineraries import (
        FakeGroqClient,
        create_destination,
        itinerary_request,
        valid_ai_response,
    )

    configure_ai(monkeypatch)  # sets GROQ_MODEL_FALLBACK=fallback-model
    monkeypatch.setenv("FALLBACK_LLM_API_KEY", "key")
    monkeypatch.setenv("FALLBACK_LLM_MODEL", "gemini-flash")
    monkeypatch.setenv("FALLBACK_LLM_PRIMARY_FOR_ITINERARIES", "false")
    get_settings.cache_clear()
    destination = create_destination(client)
    fake = FakeGroqClient(
        ["not json", "still not json", valid_ai_response(destination_id=destination["destination_id"])]
    )
    client.app.dependency_overrides[get_groq_client] = lambda: fake

    response = client.post(
        "/api/v1/ai/itineraries/generate",
        headers=user_headers(client),
        json=itinerary_request(destination["destination_id"]),
    )

    assert response.status_code == 200
    assert [(c["model"], c["provider"]) for c in fake.calls] == [
        ("quality-model", "groq"),
        ("quality-model", "groq"),
        ("gemini-flash", "fallback_llm"),
    ]


def test_itinerary_prefers_fallback_llm_when_enabled(client, monkeypatch):
    from tests.test_phase5_ai_itineraries import (
        FakeGroqClient,
        create_destination,
        itinerary_request,
        valid_ai_response,
    )

    configure_ai(monkeypatch)
    monkeypatch.setenv("FALLBACK_LLM_API_KEY", "key")
    monkeypatch.setenv("FALLBACK_LLM_MODEL", "gemini-flash")
    monkeypatch.setenv("FALLBACK_LLM_PRIMARY_FOR_ITINERARIES", "true")
    get_settings.cache_clear()
    destination = create_destination(client)
    fake = FakeGroqClient(
        ["not json", "still not json", valid_ai_response(destination_id=destination["destination_id"])]
    )
    client.app.dependency_overrides[get_groq_client] = lambda: fake

    response = client.post(
        "/api/v1/ai/itineraries/generate",
        headers=user_headers(client),
        json=itinerary_request(destination["destination_id"]),
    )

    assert response.status_code == 200
    assert [(c["model"], c["provider"]) for c in fake.calls] == [
        ("gemini-flash", "fallback_llm"),
        ("gemini-flash", "fallback_llm"),
        ("quality-model", "groq"),
    ]


def test_chat_prefers_fallback_llm_when_enabled(client, monkeypatch):
    from tests.test_phase5_ai_itineraries import FakeGroqClient

    configure_ai(monkeypatch)
    monkeypatch.setenv("FALLBACK_LLM_API_KEY", "key")
    monkeypatch.setenv("FALLBACK_LLM_MODEL", "gemini-flash")
    monkeypatch.setenv("FALLBACK_LLM_PRIMARY_FOR_CHAT", "true")
    get_settings.cache_clear()
    fake = FakeGroqClient(['{"chat_response": "Hello from Gemini!"}'])
    client.app.dependency_overrides[get_groq_client] = lambda: fake

    response = client.post(
        "/api/v1/ai/chat/guest",
        json={"message": "Plan Samal", "history": [], "planning_state": {}},
    )

    assert response.status_code == 200
    assert [(c["model"], c["provider"]) for c in fake.calls] == [
        ("gemini-flash", "fallback_llm"),
    ]


def test_fast_path_greeting_and_short_answer_use_zero_llm_calls(client, monkeypatch):
    from tests.test_phase5_ai_itineraries import FakeGroqClient

    configure_ai(monkeypatch)
    monkeypatch.setenv("AI_FAST_PATH_ENABLED", "true")
    get_settings.cache_clear()
    fake = FakeGroqClient([])
    client.app.dependency_overrides[get_groq_client] = lambda: fake

    greet = client.post(
        "/api/v1/ai/chat/guest",
        json={"message": "hi", "history": [], "planning_state": {}},
    )
    assert greet.status_code == 200
    greet_body = greet.json()
    assert greet_body["model_id"] == "lakbay-fastpath"
    assert isinstance(greet_body["ai_generation_run_id"], int)
    assert greet_body["planning"]["recommendations"] == []
    assert greet_body["planning"]["conversation"]["ask_next"] is not None
    assert fake.calls == []

    slot = client.post(
        "/api/v1/ai/chat/guest",
        json={
            "message": "2 days",
            "history": [],
            "planning_state": {
                "origin": {"label": "Davao City"},
                "interests": ["Beaches"],
                "traveler_count": 2,
            },
        },
    )
    assert slot.status_code == 200
    slot_body = slot.json()
    assert slot_body["model_id"] == "lakbay-fastpath"
    assert slot_body["planning"]["state_updates"]["day_count"] == 2
    assert "budget" in (slot_body["planning"]["conversation"]["ask_next"] or "").lower()
    assert fake.calls == []


def test_chat_429_rescues_valid_short_answer_during_planning(client, monkeypatch):
    configure_ai(monkeypatch)
    monkeypatch.setenv("AI_FAST_PATH_ENABLED", "false")
    get_settings.cache_clear()
    fake = RateLimitedThenOkClient(fallback_fails=True)
    client.app.dependency_overrides[get_groq_client] = lambda: fake

    response = client.post(
        "/api/v1/ai/chat",
        headers=user_headers(client),
        json={
            "message": "2 days",
            "history": [],
            "use_rag": False,
            "planning_state": {"origin": {"label": "Davao City"}, "traveler_count": 2},
        },
    )
    assert response.status_code == 200
    body = response.json()
    assert body["model_id"] == "lakbay-fastpath"
    assert body["planning"]["state_updates"]["day_count"] == 2


def test_stateless_rag_chat_uses_ttl_cache_on_repeat(client, monkeypatch):
    from tests.test_phase5_ai_itineraries import FakeGroqClient

    configure_ai(monkeypatch)
    monkeypatch.setenv("AI_FAST_PATH_ENABLED", "false")
    get_settings.cache_clear()
    fake = FakeGroqClient(["Samal Island has great beaches.", "Should not be called."])
    client.app.dependency_overrides[get_groq_client] = lambda: fake

    first = client.post(
        "/api/v1/ai/chat/guest",
        json={"message": "Best beaches in Samal?", "history": [], "use_rag": True},
    )
    second = client.post(
        "/api/v1/ai/chat/guest",
        json={"message": "  best   beaches in samal? ", "history": [], "use_rag": True},
    )
    assert first.status_code == 200
    assert second.status_code == 200
    assert first.json()["chat_response"] == second.json()["chat_response"]
    assert len(fake.calls) == 1


def test_fallback_chain_supports_comma_separated_groq_models():
    settings = Settings(
        groq_model_default="primary",
        groq_model_fallback="primary, groq-b, groq-c, groq-b",
        fallback_llm_api_key="key",
        fallback_llm_model="gemini-a",
    )

    chain = select_fallback_models(
        settings=settings,
        primary_model_id=settings.groq_model_default,
        for_itinerary=False,
    )

    assert [(item.provider, item.model_id) for item in chain] == [
        ("groq", "groq-b"),
        ("groq", "groq-c"),
        ("fallback_llm", "gemini-a"),
    ]


def test_chat_uses_dedicated_groq_chat_max_tokens(client, monkeypatch):
    configure_ai(monkeypatch)
    monkeypatch.setenv("AI_FAST_PATH_ENABLED", "false")
    get_settings.cache_clear()
    recorded_max_tokens: list[int | None] = []

    class RecordingClient:
        async def create_chat_completion(self, *, model, max_tokens=None, **_kwargs):
            recorded_max_tokens.append(max_tokens)
            return GroqChatCompletion(
                model=model,
                content="Davao offers parks, beaches, and mountain views.",
                prompt_tokens=10,
                completion_tokens=10,
                total_tokens=20,
            )

    client.app.dependency_overrides[get_groq_client] = lambda: RecordingClient()
    response = client.post(
        "/api/v1/ai/chat/guest",
        json={"message": "Tell me about Davao.", "history": [], "use_rag": False},
    )

    assert response.status_code == 200
    assert recorded_max_tokens == [1024]


class _AlwaysRateLimitedClient:
    async def create_chat_completion(self, **_kwargs):
        raise GroqRateLimitError("Rate limited.", retry_after_seconds=16)


def test_chat_429_rescues_browse_and_named_place_pick_during_planning(client, monkeypatch):
    from tests.test_phase5_ai_itineraries import admin_headers, create_destination

    configure_ai(monkeypatch)
    monkeypatch.setenv("AI_FAST_PATH_ENABLED", "false")
    get_settings.cache_clear()

    admin = admin_headers(client)
    bemwa = create_destination(
        client,
        headers=admin,
        name="Bemwa Farm",
        category="farm",
        vibes="nature",
        activities="sightseeing",
    )

    client.app.dependency_overrides[get_groq_client] = lambda: _AlwaysRateLimitedClient()
    headers = user_headers(client)

    browse_res = client.post(
        "/api/v1/ai/chat",
        headers=headers,
        json={
            "message": "Show me farms",
            "history": [],
            "planning_state": {"destination_ids": []},
        },
    )
    assert browse_res.status_code == 200
    browse_body = browse_res.json()
    assert browse_body["model_id"] == "lakbay-fastpath"
    assert any(
        item["destination_id"] == bemwa["destination_id"]
        for item in browse_body["planning"]["recommendations"]
    )

    pick_res = client.post(
        "/api/v1/ai/chat",
        headers=headers,
        json={
            "message": "Add Bemwa Farm",
            "history": [],
            "planning_state": {"destination_ids": []},
        },
    )
    assert pick_res.status_code == 200
    pick_body = pick_res.json()
    assert pick_body["model_id"] == "lakbay-fastpath"
    assert bemwa["destination_id"] in pick_body["planning"]["state_updates"]["destination_ids"]


def test_chat_429_rescues_rag_factual_question_and_preserves_unrescued_429(client, monkeypatch):
    from tests.test_phase5_ai_itineraries import admin_headers, create_destination

    configure_ai(monkeypatch)
    monkeypatch.setenv("AI_FAST_PATH_ENABLED", "false")
    get_settings.cache_clear()

    admin = admin_headers(client)
    create_destination(
        client,
        headers=admin,
        name="Eden Nature Park",
        category="nature",
        entrance_fee="PHP 350",
        operating_hours="8:00 AM - 5:00 PM",
    )

    client.app.dependency_overrides[get_groq_client] = lambda: _AlwaysRateLimitedClient()
    headers = user_headers(client)

    rag_res = client.post(
        "/api/v1/ai/chat",
        headers=headers,
        json={"message": "How much is the entrance fee for Eden Nature Park?", "history": []},
    )
    assert rag_res.status_code == 200
    rag_body = rag_res.json()
    assert rag_body["model_id"] == "lakbay-fastpath"
    assert "Eden Nature Park" in rag_body["chat_response"]
    assert "350" in rag_body["chat_response"]

    hi_res = client.post(
        "/api/v1/ai/chat",
        headers=headers,
        json={"message": "hi", "history": [], "use_rag": False},
    )
    assert hi_res.status_code == 429


def test_picked_planning_turn_ignores_stale_history_place_and_rescues_with_chosen_places(
    client, monkeypatch,
):
    from tests.test_phase5_ai_itineraries import admin_headers, create_destination

    configure_ai(monkeypatch)
    monkeypatch.setenv("AI_FAST_PATH_ENABLED", "false")
    get_settings.cache_clear()

    admin = admin_headers(client)
    create_destination(
        client,
        headers=admin,
        name="Eden Nature Park",
        category="nature resort",
        district="Davao City",
        location="Toril, Davao City",
    )
    paradise = create_destination(
        client,
        headers=admin,
        name="Paradise Island Resort",
        category="beach resort",
        district="Davao del Norte",
        location="Samal",
    )
    maria = create_destination(
        client,
        headers=admin,
        name="Maria Clara Resort",
        category="beach resort",
        district="Davao del Norte",
        location="Samal",
    )
    hagimit = create_destination(
        client,
        headers=admin,
        name="Hagimit Falls",
        category="waterfall",
        district="Davao del Norte",
        location="Samal",
    )

    client.app.dependency_overrides[get_groq_client] = lambda: _AlwaysRateLimitedClient()
    headers = user_headers(client)
    state = {
        "destination_ids": [
            paradise["destination_id"],
            maria["destination_id"],
            hagimit["destination_id"],
        ],
        "interests": ["nature"],
        "traveler_count": 2,
        "day_count": 2,
        "total_budget": 10000,
        "activity_level": "easy",
    }

    for prompt in ("Plan a trip with my 3 picks.", "let's continue"):
        res = client.post(
            "/api/v1/ai/chat",
            headers=headers,
            json={
                "message": prompt,
                "history": [{"role": "user", "content": "Tell me about Eden Nature Park"}],
                "planning_state": state,
            },
        )
        assert res.status_code == 200
        body = res.json()
        assert body["model_id"] == "lakbay-fastpath"
        assert "Eden Nature Park" not in body["chat_response"]
        assert "Paradise Island Resort" in body["chat_response"]
        assert "Maria Clara Resort" in body["chat_response"]
        assert "Hagimit Falls" in body["chat_response"]
        assert body["retrieved_context"] == []


def test_rag_rescue_formats_deduped_location_and_peso(client, monkeypatch):
    from tests.test_phase5_ai_itineraries import admin_headers, create_destination

    configure_ai(monkeypatch)
    monkeypatch.setenv("AI_FAST_PATH_ENABLED", "false")
    get_settings.cache_clear()

    admin = admin_headers(client)
    create_destination(
        client,
        headers=admin,
        name="Eden Nature Park",
        category="nature resort",
        district="Davao City",
        location="Toril, Davao City",
        estimated_cost=4200,
    )

    client.app.dependency_overrides[get_groq_client] = lambda: _AlwaysRateLimitedClient()
    res = client.post(
        "/api/v1/ai/chat",
        headers=user_headers(client),
        json={"message": "What is the estimated cost of Eden Nature Park?", "history": []},
    )
    assert res.status_code == 200
    reply = res.json()["chat_response"]
    assert "Davao City, Davao City" not in reply
    assert "Toril, Davao City" in reply
    assert "₱4,200" in reply
    assert "Lakbay's Davao guide" in reply


