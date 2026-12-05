"""Tests for privacy-first public destination memories and estimated route segments."""

from app.core.config import get_settings
from tests.test_phase7_trips import (
    DESTINATION_A,
    admin_headers,
    create_destination,
    user_headers,
)


def _create_trip_with_destination(client, headers, destination_id: int) -> int:
    res = client.post(
        "/api/v1/trips",
        headers=headers,
        json={
            "title": "Davao Memory Trip",
            "destination_ids": [destination_id],
        },
    )
    assert res.status_code == 201, res.text
    return res.json()["trip_id"]


def test_public_destination_memories_privacy_and_pagination(client) -> None:
    admin = admin_headers(client)
    dest_id = create_destination(client, admin, DESTINATION_A)["destination_id"]
    owner = user_headers(client, email="mem-owner@example.com")
    trip_id = _create_trip_with_destination(client, owner, dest_id)

    # 1. Default memory is private (is_public=False)
    private_res = client.post(
        f"/api/v1/trips/{trip_id}/memories",
        headers=owner,
        json={
            "image_url": "https://res.cloudinary.com/demo/image/upload/v1/private.jpg",
            "destination_id": dest_id,
            "caption": "Private journal photo",
        },
    )
    assert private_res.status_code == 201, private_res.text
    assert private_res.json()["is_public"] is False

    # Public endpoint must NOT include private memory
    pub_res = client.get(f"/api/v1/destinations/{dest_id}/memories")
    assert pub_res.status_code == 200, pub_res.text
    assert pub_res.json() == []

    # 2. Create public memory
    public_res = client.post(
        f"/api/v1/trips/{trip_id}/memories",
        headers=owner,
        json={
            "image_url": "https://res.cloudinary.com/demo/image/upload/v1/public1.jpg",
            "destination_id": dest_id,
            "caption": "Sunny morning view",
            "is_public": True,
        },
    )
    assert public_res.status_code == 201, public_res.text
    pub_mem_id = public_res.json()["trip_memory_id"]
    assert public_res.json()["is_public"] is True

    # 3. Toggle private memory to public via PATCH
    patch_res = client.patch(
        f"/api/v1/trips/{trip_id}/memories/{private_res.json()['trip_memory_id']}",
        headers=owner,
        json={"is_public": True},
    )
    assert patch_res.status_code == 200, patch_res.text
    assert patch_res.json()["is_public"] is True

    # Public endpoint now returns 2 memories with safe attribution only
    pub_list = client.get(f"/api/v1/destinations/{dest_id}/memories?limit=10&offset=0")
    assert pub_list.status_code == 200
    items = pub_list.json()
    assert len(items) == 2
    for item in items:
        assert "trip_id" not in item
        assert "user_id" not in item
        assert "uploaded_by_user_id" not in item
        assert "uploaded_by_email" not in item
        assert "email" not in item
        assert item["traveler_display_name"]
        assert item["destination_id"] == dest_id

    # Pagination
    page2 = client.get(f"/api/v1/destinations/{dest_id}/memories?limit=1&offset=1")
    assert page2.status_code == 200
    assert len(page2.json()) == 1

    # 4. Soft-deleted public memory disappears from public endpoint
    del_res = client.delete(
        f"/api/v1/trips/{trip_id}/memories/{pub_mem_id}",
        headers=owner,
    )
    assert del_res.status_code == 200
    pub_after_delete = client.get(f"/api/v1/destinations/{dest_id}/memories")
    assert pub_after_delete.status_code == 200
    assert len(pub_after_delete.json()) == 1


def test_estimated_public_transport_route_emits_unrouted_segments(
    client, monkeypatch,
) -> None:
    monkeypatch.setenv("MAPBOX_DIRECTIONS_TOKEN", "")
    monkeypatch.setenv("OSRM_BASE_URL", "")
    monkeypatch.setenv("OSRM_WALKING_BASE_URL", "")
    monkeypatch.setenv("GOOGLE_ROUTES_API_KEY", "")
    get_settings.cache_clear()
    admin = admin_headers(client)
    d1 = create_destination(client, admin, DESTINATION_A)["destination_id"]
    d2 = create_destination(
        client,
        admin,
        {
            **DESTINATION_A,
            "name": "Samal Test Beach",
            "lat": 7.0900,
            "lng": 125.6200,
        },
    )["destination_id"]

    user = user_headers(client, email="route-pt-tester@example.com")
    res = client.post(
        "/api/v1/routes/preview",
        headers=user,
        json={
            "destination_ids": [d1, d2],
            "travel_mode": "public_transport",
        },
    )
    assert res.status_code == 200, res.text
    body = res.json()
    assert body["is_estimated"] is True
    assert body["polyline"] is None
    assert len(body["segments"]) >= 1
    assert body["segments"][0]["mode"] == "unrouted"
    assert body["segments"][0]["is_estimated"] is True
    assert body["segments"][0]["polyline"]
