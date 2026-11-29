"""Tests for enriched AI itinerary schema and non-destructive scoped refine."""

import json
from types import SimpleNamespace

from app.integrations.groq.client import get_groq_client
from app.integrations.groq.itinerary_schema import (
    ITINERARY_REFINE_RESPONSE_FORMAT,
    ITINERARY_RESPONSE_FORMAT,
)
from tests.test_phase7_trips import (
    DESTINATION_A,
    DESTINATION_B,
    admin_headers,
    create_destination,
    user_headers,
)


class _StubGroqClient:
    def __init__(self, payload: dict) -> None:
        self.payload = payload
        self.calls: list[dict] = []

    async def create_chat_completion(self, *, model, messages, response_format=None, **kwargs):
        self.calls.append(
            {
                "model": model,
                "messages": messages,
                "response_format": response_format,
            }
        )
        return SimpleNamespace(
            content=json.dumps(self.payload),
            prompt_tokens=120,
            completion_tokens=180,
            total_tokens=300,
        )


def test_itinerary_schema_includes_rich_activity_fields() -> None:
    act_props = ITINERARY_RESPONSE_FORMAT["json_schema"]["schema"]["properties"][
        "options"
    ]["items"]["properties"]["days"]["items"]["properties"]["activities"]["items"][
        "properties"
    ]
    for field in (
        "duration_minutes",
        "category",
        "transit_buffer_minutes",
        "why_this_fits",
        "local_tip",
    ):
        assert field in act_props
    assert "change_summary" in ITINERARY_REFINE_RESPONSE_FORMAT["json_schema"]["schema"]["properties"]


def test_scoped_refine_preserves_pinned_stops_and_untouched_days(client) -> None:
    admin = admin_headers(client)
    a = create_destination(client, admin, DESTINATION_A)["destination_id"]
    b = create_destination(client, admin, DESTINATION_B)["destination_id"]
    user = user_headers(client, email="ai-refine-tester@example.com")

    # Simulate an LLM that tries to drop the pinned stop on Day 1 AND alter Day 2
    stub = _StubGroqClient(
        {
            "change_summary": "Swapped Day 1 afternoon stop for a relaxed cafe.",
            "days": [
                {
                    "day": 1,
                    "title": "Day 1 - Relaxed Samal",
                    "summary": "Slower coastal pace",
                    "activities": [
                        {
                            "time": "13:00",
                            "duration_minutes": 90,
                            "category": "food",
                            "transit_buffer_minutes": 20,
                            "title": "Seaside Coffee Break",
                            "description": "Unwind with local Davao coffee.",
                            "destination_id": None,
                            "accommodation_id": None,
                            "transportation_id": None,
                            "estimated_cost": "250.00",
                            "notes": None,
                            "why_this_fits": "Gives midday shade",
                            "local_tip": "Try tablea hot chocolate",
                        }
                    ],
                },
                {
                    "day": 2,
                    "title": "Day 2 - LLM Tried To Alter This",
                    "summary": "Should be ignored because scope=day target=1",
                    "activities": [
                        {
                            "time": "10:00",
                            "duration_minutes": 60,
                            "category": "sightseeing",
                            "transit_buffer_minutes": 15,
                            "title": "Unauthorized Day 2 Change",
                            "description": "Should not appear",
                            "destination_id": b,
                            "accommodation_id": None,
                            "transportation_id": None,
                            "estimated_cost": "999.00",
                            "notes": None,
                            "why_this_fits": None,
                            "local_tip": None,
                        }
                    ],
                },
            ],
        }
    )

    client.app.dependency_overrides[get_groq_client] = lambda: stub
    try:
        res = client.post(
            "/api/v1/ai/itineraries/refine",
            headers=user,
            json={
                "scope": "day",
                "target_day_number": 1,
                "instruction": "Make Day 1 afternoon more relaxed with a coffee stop",
                "destination_ids": [a, b],
                "days": [
                    {
                        "day": 1,
                        "title": "Day 1 - Samal",
                        "summary": "Busy coastal day",
                        "activities": [
                            {
                                "time": "08:30",
                                "duration_minutes": 120,
                                "category": "sightseeing",
                                "title": "Pinned Waterfall Morning",
                                "description": "Must-visit morning swim.",
                                "destination_id": a,
                                "estimated_cost": "200.00",
                                "is_pinned": True,
                            },
                            {
                                "time": "14:00",
                                "duration_minutes": 120,
                                "category": "sightseeing",
                                "title": "Busy Afternoon Tour",
                                "description": "Packed tour.",
                                "destination_id": a,
                                "estimated_cost": "600.00",
                                "is_pinned": False,
                            },
                        ],
                    },
                    {
                        "day": 2,
                        "title": "Day 2 - Highlands",
                        "summary": "Original Day 2",
                        "activities": [
                            {
                                "time": "09:00",
                                "duration_minutes": 90,
                                "category": "sightseeing",
                                "title": "Original Highland Stop",
                                "description": "Original description.",
                                "destination_id": b,
                                "estimated_cost": "300.00",
                                "is_pinned": False,
                            }
                        ],
                    },
                ],
            },
        )
    finally:
        client.app.dependency_overrides.pop(get_groq_client, None)

    assert res.status_code == 200, res.text
    body = res.json()
    assert body["scope"] == "day"
    assert body["cost_source"] == "ai_draft_estimate"
    assert "Pinned Waterfall Morning" in body["preserved_pinned_titles"]

    # Day 1 keeps the pinned stop deterministically AND includes the new coffee stop
    day1_titles = [act["title"] for act in body["after_days"][0]["activities"]]
    assert "Pinned Waterfall Morning" in day1_titles
    assert "Seaside Coffee Break" in day1_titles

    # Day 2 is guaranteed untouched because scope == "day" and target_day_number == 1
    assert body["after_days"][1]["title"] == "Day 2 - Highlands"
    assert body["after_days"][1]["activities"][0]["title"] == "Original Highland Stop"

    # Cost delta math: before = 200 + 600 + 300 = 1100; after = 200 + 250 + 300 = 750 -> -350
    assert body["before_total_cost"] == "1100.00"
    assert body["after_total_cost"] == "750.00"
    assert body["cost_delta"] == "-350.00"
