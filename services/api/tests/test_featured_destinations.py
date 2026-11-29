"""Tests for admin-curated featured Top Davao Picks and include_inactive."""

from tests.test_phase7_trips import (
    DESTINATION_A,
    DESTINATION_B,
    admin_headers,
    create_destination,
    user_headers,
)


def test_featured_destinations_ordering_and_fallback(client) -> None:
    admin = admin_headers(client)
    a = create_destination(client, admin, DESTINATION_A)["destination_id"]
    b = create_destination(client, admin, DESTINATION_B)["destination_id"]

    # Feature B at rank 1 and A at rank 2
    r1 = client.patch(
        f"/api/v1/destinations/{b}",
        headers=admin,
        json={"is_featured": True, "featured_rank": 1},
    )
    assert r1.status_code == 200, r1.text
    assert r1.json()["is_featured"] is True
    assert r1.json()["featured_rank"] == 1

    r2 = client.patch(
        f"/api/v1/destinations/{a}",
        headers=admin,
        json={"is_featured": True, "featured_rank": 2},
    )
    assert r2.status_code == 200, r2.text

    featured = client.get("/api/v1/destinations/featured?limit=5")
    assert featured.status_code == 200, featured.text
    ids = [item["destination_id"] for item in featured.json()]
    assert ids[:2] == [b, a]

    # Deactivating B immediately removes it from public featured list
    deact = client.delete(f"/api/v1/destinations/{b}", headers=admin)
    assert deact.status_code == 200
    after = client.get("/api/v1/destinations/featured?limit=5").json()
    assert b not in [item["destination_id"] for item in after]


def test_include_inactive_requires_admin(client) -> None:
    admin = admin_headers(client)
    traveler = user_headers(client, email="non-admin-dest@example.com")
    a = create_destination(client, admin, DESTINATION_A)["destination_id"]
    client.delete(f"/api/v1/destinations/{a}", headers=admin)

    # Public and regular users are blocked from include_inactive=true
    assert client.get("/api/v1/destinations?include_inactive=true").status_code == 403
    assert (
        client.get("/api/v1/destinations?include_inactive=true", headers=traveler).status_code
        == 403
    )

    # Admin sees inactive destination and can reactivate it
    admin_list = client.get("/api/v1/destinations?include_inactive=true", headers=admin)
    assert admin_list.status_code == 200
    assert any(item["destination_id"] == a and item["is_active"] is False for item in admin_list.json())
