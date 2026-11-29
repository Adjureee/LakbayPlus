"""Trip planner itinerary CRUD and checklist persistence tests."""

from tests.test_phase7_trips import (
    DESTINATION_A,
    DESTINATION_B,
    admin_headers,
    create_destination,
    create_trip,
    user_headers,
)


def _setup(client):
    admin = admin_headers(client)
    a = create_destination(client, admin, DESTINATION_A)["destination_id"]
    b = create_destination(client, admin, DESTINATION_B)["destination_id"]
    owner = user_headers(client, email="planner-crud-owner@example.com")
    trip = create_trip(client, owner, [a, b])
    return owner, trip["trip_id"], a, b


def test_replace_trip_itinerary_persists_rich_stops_and_custom_pins(client) -> None:
    owner, trip_id, a, b = _setup(client)

    payload = {
        "itinerary_days": [
            {
                "day_number": 1,
                "title": "Day 1 - Coastal Highlights",
                "summary": "Relaxed morning start with a pinned viewpoint",
                "activities": [
                    {
                        "activity_order": 1,
                        "time": "08:30",
                        "title": "Morning Swim",
                        "description": "Arrive early before boat tours peak.",
                        "destination_id": a,
                        "estimated_cost": "250.00",
                        "notes": "Bring aqua shoes",
                        "duration_minutes": 120,
                        "category": "sightseeing",
                        "why_this_fits": "Matches your beach preference",
                        "local_tip": "Gates open at 8:00 AM",
                        "is_pinned": True,
                    },
                    {
                        "activity_order": 2,
                        "time": "12:00",
                        "title": "Harbor Grill Lunch",
                        "description": "Custom seafood spot near the pier.",
                        "destination_id": None,
                        "estimated_cost": "450.00",
                        "duration_minutes": 75,
                        "category": "food",
                        "lat": 7.0812,
                        "lng": 125.6123,
                        "local_tip": "Cash only on weekdays",
                        "is_pinned": False,
                    },
                ],
            },
            {
                "day_number": 2,
                "title": "Day 2 - Highlands",
                "activities": [
                    {
                        "activity_order": 1,
                        "time": "09:00",
                        "title": "Ridge Viewpoint",
                        "destination_id": b,
                        "estimated_cost": "300.00",
                        "duration_minutes": 90,
                        "category": "sightseeing",
                    },
                ],
            },
        ],
    }

    res = client.put(
        f"/api/v1/trips/{trip_id}/itinerary",
        headers=owner,
        json=payload,
    )
    assert res.status_code == 200, res.text
    body = res.json()
    assert body["estimated_total_cost"] == "1000.00"
    assert [d["destination_id"] for d in body["destinations"]] == [a, b]
    assert len(body["itinerary_days"]) == 2

    day1_acts = body["itinerary_days"][0]["activities"]
    assert len(day1_acts) == 2
    assert day1_acts[0]["duration_minutes"] == 120
    assert day1_acts[0]["category"] == "sightseeing"
    assert day1_acts[0]["why_this_fits"] == "Matches your beach preference"
    assert day1_acts[0]["local_tip"] == "Gates open at 8:00 AM"
    assert day1_acts[0]["is_pinned"] is True

    assert day1_acts[1]["destination_id"] is None
    assert day1_acts[1]["lat"] == 7.0812
    assert day1_acts[1]["lng"] == 125.6123

    # Verify persistence on fresh GET
    fetched = client.get(f"/api/v1/trips/{trip_id}", headers=owner)
    assert fetched.status_code == 200
    assert fetched.json()["itinerary_days"][0]["activities"][0]["is_pinned"] is True
    assert fetched.json()["itinerary_days"][0]["activities"][1]["lat"] == 7.0812


def test_replace_trip_itinerary_reorders_and_moves_stops_across_days(client) -> None:
    owner, trip_id, a, b = _setup(client)

    first = client.put(
        f"/api/v1/trips/{trip_id}/itinerary",
        headers=owner,
        json={
            "itinerary_days": [
                {
                    "day_number": 1,
                    "title": "Day 1",
                    "activities": [
                        {"activity_order": 1, "title": "Stop A", "destination_id": a, "estimated_cost": "100.00"},
                        {"activity_order": 2, "title": "Stop B", "destination_id": b, "estimated_cost": "200.00"},
                    ],
                }
            ]
        },
    )
    assert first.status_code == 200, first.text

    # Reorder and split across 2 days (verifies no unique constraint collision on day_number/stop_order)
    second = client.put(
        f"/api/v1/trips/{trip_id}/itinerary",
        headers=owner,
        json={
            "itinerary_days": [
                {
                    "day_number": 1,
                    "title": "Day 1",
                    "activities": [
                        {"activity_order": 1, "title": "Stop B", "destination_id": b, "estimated_cost": "200.00"},
                    ],
                },
                {
                    "day_number": 2,
                    "title": "Day 2",
                    "activities": [
                        {"activity_order": 1, "title": "Stop A", "destination_id": a, "estimated_cost": "100.00"},
                    ],
                },
            ]
        },
    )
    assert second.status_code == 200, second.text
    body = second.json()
    assert [d["destination_id"] for d in body["destinations"]] == [b, a]
    assert body["itinerary_days"][0]["activities"][0]["title"] == "Stop B"
    assert body["itinerary_days"][1]["activities"][0]["title"] == "Stop A"


def test_patch_trip_persists_checklist(client) -> None:
    owner, trip_id, _, _ = _setup(client)
    checklist = [
        {"id": "pack-1", "label": "Reef-safe sunscreen", "category": "Beach", "checked": True},
        {"id": "pack-2", "label": "Waterproof dry bag", "category": "Gear", "checked": False},
    ]
    res = client.patch(
        f"/api/v1/trips/{trip_id}",
        headers=owner,
        json={"checklist": checklist},
    )
    assert res.status_code == 200, res.text
    assert res.json()["checklist"] == checklist

    fetched = client.get(f"/api/v1/trips/{trip_id}", headers=owner)
    assert fetched.status_code == 200
    assert fetched.json()["checklist"] == checklist


def test_archived_trip_rejects_itinerary_replace(client) -> None:
    owner, trip_id, a, _ = _setup(client)
    arch = client.delete(f"/api/v1/trips/{trip_id}", headers=owner)
    assert arch.status_code == 200

    res = client.put(
        f"/api/v1/trips/{trip_id}/itinerary",
        headers=owner,
        json={
            "itinerary_days": [
                {
                    "day_number": 1,
                    "title": "Day 1",
                    "activities": [{"activity_order": 1, "title": "Stop A", "destination_id": a}],
                }
            ]
        },
    )
    assert res.status_code == 409
