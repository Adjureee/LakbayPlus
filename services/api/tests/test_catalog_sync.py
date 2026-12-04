"""Tests for $0 DB-cached catalog sync policy, cooldown lock, guardrails, and public transit segments."""

from datetime import datetime, timedelta, timezone
from decimal import Decimal
import json

from app.core.config import get_settings
from app.features.accommodations.models import Accommodation
from app.features.catalog_sync.service import CatalogSyncService
from app.features.destinations.models import Destination
from app.integrations.osm.client import OSMClient
from app.integrations.osrm.client import get_osrm_client
from app.integrations.osrm.schemas import OSRMLeg, OSRMRouteResult, OSRMStep
from app.integrations.serpapi.client import HotelRateMatch, SerpApiHotelsClient
from tests.test_phase5_ai_itineraries import (
    FakeGroqClient,
    admin_headers,
    create_accommodation,
    create_destination,
    user_headers,
)
from tests.test_phase6_routes import FakeOSRMClient


class _FakeSerpApiClient(SerpApiHotelsClient):
    def __init__(self, matches: dict[str, HotelRateMatch]) -> None:
        super().__init__()
        self.matches = matches
        self.calls: list[str] = []

    async def lookup_hotel_rate(self, *, name: str, district: str | None = None, check_in=None):
        self.calls.append(name)
        return self.matches.get(name)


class _FakeOSMClient(OSMClient):
    def __init__(self, tags_by_name: dict[str, dict]) -> None:
        super().__init__()
        self.tags_by_name = tags_by_name
        self.calls: list[str] = []

    async def search(self, *, name: str, lat: float, lng: float, radius_m: int):
        self.calls.append(name)
        tags = self.tags_by_name.get(name)
        return [{"type": "node", "id": 1, "tags": tags}] if tags else []


def test_catalog_sync_admin_endpoints_and_interval_cooldown(client, monkeypatch) -> None:
    admin = admin_headers(client)
    user = user_headers(client)

    # Non-admins cannot read or trigger sync.
    assert client.get("/api/v1/admin/catalog-sync", headers=user).status_code == 403
    assert client.patch("/api/v1/admin/catalog-sync", headers=user, json={"sync_interval_days": 14}).status_code == 403

    status_resp = client.get("/api/v1/admin/catalog-sync", headers=admin)
    assert status_resp.status_code == 200
    assert status_resp.json()["sync_interval_days"] == 30

    patch_resp = client.patch(
        "/api/v1/admin/catalog-sync",
        headers=admin,
        json={"sync_interval_days": 30, "max_price_delta_pct": 50},
    )
    assert patch_resp.status_code == 200
    assert patch_resp.json()["sync_interval_days"] == 30

    # Dry-run and real run succeed cleanly without requiring SERPAPI_API_KEY.
    run_resp = client.post(
        "/api/v1/admin/catalog-sync/run",
        headers=admin,
        json={"dry_run": False, "force": False, "source": "serpapi"},
    )
    assert run_resp.status_code == 200
    body = run_resp.json()
    assert body["status"] == "completed"
    assert body["serpapi_calls_made"] == 0

    # Second run inside the 30-day window hits cooldown lock (0 API calls).
    cooldown_resp = client.post(
        "/api/v1/admin/catalog-sync/run",
        headers=admin,
        json={"dry_run": False, "force": False, "source": "serpapi"},
    )
    assert cooldown_resp.status_code == 200
    assert cooldown_resp.json()["status"] == "skipped_within_interval"
    assert cooldown_resp.json()["serpapi_calls_made"] == 0

    # Explicit force=True bypasses cooldown when admin requests it.
    forced_resp = client.post(
        "/api/v1/admin/catalog-sync/run",
        headers=admin,
        json={"dry_run": False, "force": True, "source": "serpapi"},
    )
    assert forced_resp.status_code == 200
    assert forced_resp.json()["status"] == "completed"


def test_catalog_sync_service_enforces_delta_guard_cooldown_and_osm_fill(client, monkeypatch) -> None:
    import asyncio
    from sqlalchemy.ext.asyncio import AsyncSession

    admin = admin_headers(client)
    stay_ok = create_destination(
        client,
        headers=admin,
        name="Seda Abreeza Davao",
        category="hotel",
        estimated_cost="5000.00",
        operating_hours=None,
    )
    create_accommodation(
        client,
        destination_id=stay_ok["destination_id"],
        headers=admin,
        price="5000.00",
    )
    stay_spike = create_destination(
        client,
        headers=admin,
        name="Spike Resort Samal",
        category="beach resort",
        estimated_cost="2000.00",
    )
    create_accommodation(
        client,
        destination_id=stay_spike["destination_id"],
        headers=admin,
        price="2000.00",
    )
    park = create_destination(
        client,
        headers=admin,
        name="Coastal Eco Park",
        category="park",
        operating_hours=None,
        entrance_fee=None,
    )

    monkeypatch.setenv("SERPAPI_API_KEY", "test-free-key")
    get_settings.cache_clear()

    fake_serp = _FakeSerpApiClient({
        "Seda Abreeza Davao": HotelRateMatch(
            matched_name="Seda Abreeza Hotel",
            score=1.0,
            nightly_rate_php=Decimal("5800.00"),  # +16% <= 50% guard
            lowest_rate_php=Decimal("5800.00"),
            check_in_time="2:00 PM",
            check_out_time="12:00 PM",
            source_link="https://www.google.com/hotels/seda",
        ),
        "Spike Resort Samal": HotelRateMatch(
            matched_name="Spike Resort Samal",
            score=1.0,
            nightly_rate_php=Decimal("9900.00"),  # +395% outlier (>50%)
            lowest_rate_php=Decimal("9900.00"),
            check_in_time=None,
            check_out_time=None,
            source_link=None,
        ),
    })
    fake_osm = _FakeOSMClient({
        "Coastal Eco Park": {"opening_hours": "Mo-Su 06:00-18:00", "fee": "no"},
    })

    # Inspect internal TestClient session provider cleanly.
    from app.db.session import get_db_session
    dep_override = client.app.dependency_overrides[get_db_session]

    async def _run_once(*, force: bool = False):
        agen = dep_override()
        session: AsyncSession = await anext(agen)
        try:
            svc = CatalogSyncService(
                session, serpapi_client=fake_serp, osm_client=fake_osm,
            )
            return await svc.run_sync(dry_run=False, force=force)
        finally:
            await agen.aclose()

    first = asyncio.run(_run_once(force=False))
    assert first.status == "completed"
    assert first.serpapi_calls_made == 2
    assert first.stays_updated == 1
    assert first.osm_updated == 1
    assert len(first.flagged_anomalies) == 1
    assert first.flagged_anomalies[0].name == "Spike Resort Samal"

    # Immediate 2nd run must hit 30-day lock with ZERO extra SerpApi/OSM calls.
    second = asyncio.run(_run_once(force=False))
    assert second.status == "skipped_within_interval"
    assert len(fake_serp.calls) == 2
    assert len(fake_osm.calls) == 1

    # Verify traveler GET reflects cached DB update without triggering SerpApi.
    seda_detail = client.get(f"/api/v1/destinations/{stay_ok['destination_id']}").json()
    assert Decimal(str(seda_detail["estimated_cost"])) == Decimal("5800.00")
    assert "2:00 PM" in seda_detail["operating_hours"]

    spike_detail = client.get(f"/api/v1/destinations/{stay_spike['destination_id']}").json()
    assert Decimal(str(spike_detail["estimated_cost"])) == Decimal("2000.00")

    park_detail = client.get(f"/api/v1/destinations/{park['destination_id']}").json()
    assert park_detail["operating_hours"] == "Mo-Su 06:00-18:00"
    assert park_detail["entrance_fee"] == "Free admission"

    # Admin can approve and override/apply the flagged anomaly in one call.
    anomaly_resp = client.post(
        f"/api/v1/admin/catalog-sync/anomalies/{stay_spike['destination_id']}",
        headers=admin,
        json={"action": "apply", "override_price": 4500.00},
    )
    assert anomaly_resp.status_code == 200, anomaly_resp.text
    updated_spike = client.get(f"/api/v1/destinations/{stay_spike['destination_id']}").json()
    assert Decimal(str(updated_spike["estimated_cost"])) == Decimal("4500.00")
    assert "4,500.00" in updated_spike["overnight_fee"]
    # Non-admins cannot apply anomalies.
    non_admin_resp = client.post(
        f"/api/v1/admin/catalog-sync/anomalies/{stay_spike['destination_id']}",
        headers=user_headers(client),
        json={"action": "dismiss"},
    )
    assert non_admin_resp.status_code == 403
    get_settings.cache_clear()


def test_public_transport_preview_returns_solid_road_segments_and_schedule_flag(client) -> None:
    admin = admin_headers(client)
    d1 = create_destination(client, headers=admin, name="Davao Spot One")["destination_id"]
    d2 = create_destination(
        client, headers=admin, name="Davao Spot Two", lat=7.0994, lng=125.6197,
    )["destination_id"]
    user = user_headers(client)

    osrm_result = OSRMRouteResult(
        total_distance_meters=5200,
        total_duration_seconds=600,
        legs=[
            OSRMLeg(
                distance_meters=5200,
                duration_seconds=600,
                steps=[
                    OSRMStep(
                        distance_meters=5200,
                        duration_seconds=600,
                        maneuver_type="depart",
                        road_name="J.P. Laurel Ave",
                    )
                ],
            )
        ],
        polyline="_p~iF~ps|U_ulLnnqC_mqNvxq`@",
    )
    client.app.dependency_overrides[get_osrm_client] = lambda: FakeOSRMClient(
        preview_result=osrm_result,
    )

    resp = client.post(
        "/api/v1/routes/preview",
        headers=user,
        json={"destination_ids": [d1, d2], "travel_mode": "public_transport"},
    )
    assert resp.status_code == 200, resp.text
    body = resp.json()
    assert body["travel_mode"] == "public_transport"
    # Top-level schedule estimate stays True, while explicit road segment proves geometry is real street data.
    assert body["is_estimated"] is True
    assert body["polyline"] == "_p~iF~ps|U_ulLnnqC_mqNvxq`@"
    assert len(body["segments"]) == 1
    assert body["segments"][0]["mode"] == "road"
    assert body["segments"][0]["is_estimated"] is False
    assert body["segments"][0]["polyline"] == "_p~iF~ps|U_ulLnnqC_mqNvxq`@"
