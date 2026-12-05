"""Tests for async AI jobs, disconnect-shielded persistence, and push notifications."""

import time

from app.features.ai.background_jobs import drain_background_ai_tasks
from app.integrations.groq.client import get_groq_client
from app.integrations.push.client import (
    reset_fcm_sender_for_test,
    set_fcm_sender_for_test,
)
from tests.test_phase5_ai_itineraries import (
    FakeGroqClient,
    configure_ai,
    create_destination,
    itinerary_request,
    user_headers,
    valid_ai_response,
)


def _wait_for_run_done(client, headers: dict[str, str], run_id: int) -> dict:
    portal = getattr(client, "portal", None)
    if portal is not None:
        portal.call(drain_background_ai_tasks)
    for _ in range(60):
        res = client.get(f"/api/v1/ai/runs/{run_id}", headers=headers)
        assert res.status_code == 200, res.text
        body = res.json()
        if body["status"] != "running":
            return body
        time.sleep(0.05)
    raise AssertionError(f"AI run {run_id} did not finish within timeout.")


def test_async_itinerary_job_persists_payload_and_sends_push(client, monkeypatch) -> None:
    configure_ai(monkeypatch)
    destination = create_destination(client)
    dest_id = destination["destination_id"]
    valid_five = valid_ai_response(destination_id=dest_id, option_count=5)
    fake_client = FakeGroqClient([valid_five])
    client.app.dependency_overrides[get_groq_client] = lambda: fake_client

    pushed: list[tuple[str, dict]] = []

    async def fake_push(device_token: str, message: dict) -> bool:
        pushed.append((device_token, message))
        return True

    set_fcm_sender_for_test(fake_push)
    try:
        headers = user_headers(client)
        reg = client.post(
            "/api/v1/notifications/device-tokens",
            headers=headers,
            json={"platform": "android", "device_token": "tok-async-ai-1"},
        )
        assert reg.status_code == 200

        start = client.post(
            "/api/v1/ai/jobs/itineraries",
            headers=headers,
            json=itinerary_request(dest_id),
        )
        assert start.status_code == 202, start.text
        run_id = start.json()["ai_generation_run_id"]
        assert start.json()["status"] == "running"

        body = _wait_for_run_done(client, headers, run_id)
        assert body["status"] == "succeeded", body.get("error_message")
        assert body["result_payload"] is not None
        assert len(body["result_payload"]["options"]) == 5

        recent = client.get("/api/v1/ai/runs/recent-ready", headers=headers)
        assert recent.status_code == 200
        assert any(r["ai_generation_run_id"] == run_id for r in recent.json())

        notifs = client.get("/api/v1/notifications", headers=headers).json()
        ai_notif = next(n for n in notifs if n["event_type"] == "ai_itinerary_ready")
        assert ai_notif["entity_type"] == "ai_run"
        assert ai_notif["entity_id"] == run_id
        assert len(pushed) == 1
        assert pushed[0][1]["data"]["entity_type"] == "ai_run"
        assert pushed[0][1]["data"]["entity_id"] == str(run_id)
        assert pushed[0][1]["android"]["notification"]["channel_id"] == "lakbay_ai_channel"

        # Another user cannot read someone else's AI run.
        other = client.post(
            "/api/v1/auth/register",
            json={
                "full_name": "Other User",
                "email": "other-ai-run@example.com",
                "password": "password123",
                "confirm_password": "password123",
            },
        ).json()["tokens"]["access_token"]
        forbidden = client.get(
            f"/api/v1/ai/runs/{run_id}",
            headers={"Authorization": f"Bearer {other}"},
        )
        assert forbidden.status_code == 404
    finally:
        reset_fcm_sender_for_test()


def test_async_chat_job_stores_payload_and_pushes(client, monkeypatch) -> None:
    configure_ai(monkeypatch)
    monkeypatch.setenv("AI_FAST_PATH_ENABLED", "true")
    headers = user_headers(client)

    pushed: list[tuple[str, dict]] = []

    async def fake_push(device_token: str, message: dict) -> bool:
        pushed.append((device_token, message))
        return True

    set_fcm_sender_for_test(fake_push)
    try:
        client.post(
            "/api/v1/notifications/device-tokens",
            headers=headers,
            json={"platform": "android", "device_token": "tok-async-chat-1"},
        )
        start = client.post(
            "/api/v1/ai/jobs/chat",
            headers=headers,
            json={"message": "hi"},
        )
        assert start.status_code == 202, start.text
        run_id = start.json()["ai_generation_run_id"]

        body = _wait_for_run_done(client, headers, run_id)
        assert body["status"] == "succeeded", body.get("error_message")
        assert "Lakbay" in body["result_payload"]["chat_response"]
        assert any(
            m["data"]["event_type"] == "ai_chat_ready"
            for _, m in pushed
        )
    finally:
        reset_fcm_sender_for_test()
