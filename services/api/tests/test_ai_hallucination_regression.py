"""Regression tests proving P0 AI hallucination vectors are blocked."""

import json
from types import SimpleNamespace

from app.features.ai.claims import check_claims, find_unsupported_claims
from app.features.ai.grounding import ground_figures
from app.features.ai.service import _ground_trip_draft
from app.integrations.groq.client import get_groq_client
from tests.test_phase7_trips import (
    DESTINATION_A,
    DESTINATION_B,
    admin_headers,
    create_destination,
    user_headers,
)


class _StubCreateChatClient:
    def __init__(self, raw_content: str) -> None:
        self.raw_content = raw_content
        self.calls: list[dict] = []

    async def create_chat_completion(self, *, model, messages, response_format=None, **kwargs):
        self.calls.append({"model": model, "messages": messages, "response_format": response_format})
        return SimpleNamespace(
            content=self.raw_content,
            prompt_tokens=100,
            completion_tokens=150,
            total_tokens=250,
        )


def test_ground_figures_blocks_cross_unit_bleed() -> None:
    """150m or 45 km in support text must not authorize ₱150 or ₱45."""
    support = "Eden Nature Park is 150m from the main road and 45 km from downtown."
    reply = (
        "Eden Nature Park entrance is ₱150. The shuttle costs ₱45. "
        "Eden Nature Park is 45 km from downtown."
    )
    cleaned, removed = ground_figures(reply, support)
    assert removed >= 2
    assert "₱150" not in cleaned
    assert "₱45" not in cleaned
    assert "45 km" in cleaned


def test_ground_figures_allows_matching_unit_and_bare_catalog_numbers() -> None:
    support = "Eden Nature Park entrance fee 350 and distance 25 km."
    reply = "Eden Nature Park entrance is ₱350 and it is 25 km away."
    cleaned, removed = ground_figures(reply, support)
    assert removed == 0
    assert "₱350" in cleaned
    assert "25 km" in cleaned


def test_claims_check_catches_multi_place_sentence_hallucinations() -> None:
    names = [(1, "Eden Nature Park"), (2, "Malagos Garden Resort")]
    support = {
        1: "Eden Nature Park mountain resort in Toril.",
        2: "Malagos Garden Resort garden resort in Baguio District.",
    }
    reply = (
        "Eden Nature Park has wheelchair ramps, and Malagos Garden Resort has free Wi-Fi."
    )
    findings = find_unsupported_claims(
        reply,
        message="Tell me about Eden and Malagos",
        support_by_place=support,
        names=names,
    )
    assert findings, "Multi-place sentence with unsupported claims must not bypass claims.py"
    cleaned, changed = check_claims(
        reply,
        mode="enforce",
        message="Tell me about Eden and Malagos",
        support_by_place=support,
        names=names,
    )
    assert changed >= 1
    assert "wheelchair ramps" not in cleaned.lower()


def test_ground_trip_draft_overwrites_invented_coords_and_scrubs_fake_prices() -> None:
    dest_a = SimpleNamespace(
        destination_id=1,
        name="Eden Nature Park",
        category="nature",
        location="Toril, Davao City",
        district="Toril",
        lat=7.0321,
        lng=125.4391,
        island_group="mainland",
        stay_duration_type="half_day",
        operating_hours="8:00 AM - 5:00 PM",
        entrance_fee="₱350",
        description="Mountain resort.",
    )
    draft = {
        "reply": "Visit Eden Nature Park for ₱9,999 per person. It is in Toril.",
        "should_create_itinerary": True,
        "days": [
            {
                "day": 1,
                "title": "Day 1",
                "summary": "Toril",
                "activities": [
                    {
                        "time": "09:00 AM",
                        "title": "Eden Nature Park",
                        "description": "Entrance is ₱9,999. Enjoy the mountain views.",
                        "destination_id": 1,
                        "category": "sightseeing",
                        "lat": 14.5995,
                        "lng": 120.9842,
                    },
                    {
                        "time": "12:00 PM",
                        "title": "Lunch Break",
                        "description": "Local lunch nearby.",
                        "destination_id": None,
                        "category": "food",
                        "lat": 14.5995,  # Invented Manila coords
                        "lng": 120.9842,
                    },
                ],
            }
        ],
    }
    grounded = _ground_trip_draft(draft, [dest_a])
    assert "₱9,999" not in grounded["reply"]
    acts = grounded["days"][0]["activities"]
    assert acts[0]["lat"] == 7.0321
    assert "₱9,999" not in acts[0]["description"]
    # Meal stop must be anchored to Eden, not invented Manila coordinates
    assert acts[1]["lat"] == 7.0321
    assert acts[1]["lng"] == 125.4391


def test_refine_drops_fabricated_destination_id_and_scrubs_invented_prices(client) -> None:
    admin = admin_headers(client)
    a = create_destination(client, admin, DESTINATION_A)["destination_id"]
    user = user_headers(client, email="ai-refine-grounding@example.com")

    payload = {
        "change_summary": "Updated Day 1 with ₱8,888 VIP pass.",
        "days": [
            {
                "day": 1,
                "title": "Day 1",
                "summary": "Grounded day",
                "activities": [
                    {
                        "time": "09:00",
                        "duration_minutes": 90,
                        "category": "sightseeing",
                        "transit_buffer_minutes": 15,
                        "title": "Invented Secret Resort",
                        "description": "Unverified spot.",
                        "destination_id": 999999,
                        "accommodation_id": None,
                        "transportation_id": None,
                        "estimated_cost": "500.00",
                        "notes": None,
                        "why_this_fits": None,
                        "local_tip": "VIP fee is ₱8,888.",
                    },
                    {
                        "time": "12:00",
                        "duration_minutes": 60,
                        "category": "food",
                        "transit_buffer_minutes": 15,
                        "title": "Local Lunch",
                        "description": "Quick lunch stop. Tickets are ₱7,777.",
                        "destination_id": None,
                        "accommodation_id": None,
                        "transportation_id": None,
                        "estimated_cost": "250.00",
                        "notes": None,
                        "why_this_fits": "Good break",
                        "local_tip": "Ask staff for today's menu.",
                    },
                ],
            }
        ],
    }
    stub = _StubCreateChatClient(json.dumps(payload))
    client.app.dependency_overrides[get_groq_client] = lambda: stub
    try:
        res = client.post(
            "/api/v1/ai/itineraries/refine",
            headers=user,
            json={
                "scope": "day",
                "target_day_number": 1,
                "instruction": "Keep it relaxed",
                "destination_ids": [a],
                "traveler_count": 2,
                "days": [
                    {
                        "day": 1,
                        "title": "Day 1",
                        "summary": "Original",
                        "activities": [
                            {
                                "time": "09:00",
                                "duration_minutes": 90,
                                "category": "sightseeing",
                                "transit_buffer_minutes": 15,
                                "title": DESTINATION_A["name"],
                                "description": "Original stop",
                                "destination_id": a,
                                "estimated_cost": "100.00",
                                "is_pinned": True,
                            }
                        ],
                    }
                ],
            },
        )
        assert res.status_code == 200, res.text
        body = res.json()
        assert "₱8,888" not in body["change_summary"]
        day1_acts = body["after_days"][0]["activities"]
        assert all(act["destination_id"] != 999999 for act in day1_acts)
        assert any(act["title"] == DESTINATION_A["name"] for act in day1_acts)
        lunch = next(act for act in day1_acts if act["title"] == "Local Lunch")
        assert "₱7,777" not in lunch["description"]
    finally:
        client.app.dependency_overrides.pop(get_groq_client, None)


def test_scrub_itinerary_options_scopes_claims_and_fees_per_activity_destination() -> None:
    """Activity tips that do not repeat the place name must still be checked
    against that activity's destination_id (no cross-place fee leakage or
    bypassed amenity claims)."""
    from decimal import Decimal
    from types import SimpleNamespace

    from app.features.ai.schemas import (
        AIItineraryActivity,
        AIItineraryDay,
        AIItineraryOption,
    )
    from app.features.ai.service import _scrub_itinerary_options

    dest_a = SimpleNamespace(
        destination_id=10,
        name="People's Park",
        category="park",
        location="Davao City",
        district="Poblacion",
        operating_hours="06:00-21:00",
        entrance_fee=Decimal("0.00"),
        description="Public urban park with sculptures.",
    )
    dest_b = SimpleNamespace(
        destination_id=20,
        name="Samal Beach Club",
        category="beach",
        location="Samal Island",
        district="Babak",
        operating_hours="08:00-18:00",
        entrance_fee=Decimal("800.00"),
        description="Beachfront resort with free Wi-Fi and swimming pool.",
    )
    opt = AIItineraryOption(
        option_number=1,
        title="Davao Day",
        summary="City stroll",
        estimated_total_cost=Decimal("0.00"),
        is_over_budget=False,
        days=[
            AIItineraryDay(
                day=1,
                title="Day 1",
                summary="Morning park",
                activities=[
                    AIItineraryActivity(
                        time="09:00",
                        duration_minutes=60,
                        category="sightseeing",
                        transit_buffer_minutes=15,
                        title="People's Park",
                        description="Relax in the park.",
                        destination_id=10,
                        estimated_cost=Decimal("0.00"),
                        local_tip="Enjoy free Wi-Fi by the fountain. Bring ₱800 for entry.",
                        notes="Open early.",
                    )
                ],
            )
        ],
    )
    scrubbed = _scrub_itinerary_options(
        options=[opt],
        destinations=[dest_a, dest_b],
        request_text="5000.00 2",
    )
    act = scrubbed[0].days[0].activities[0]
    tip = act.local_tip or ""
    assert "wi-fi" not in tip.lower()
    assert "800" not in tip
    assert "could not be verified" not in tip.lower()



def test_align_text_with_cards_blocks_sky_deck_contradiction() -> None:
    """When a catalog card is shown (e.g. Sky Deck Garden Cafe and Restaurant),
    contradictory LLM text claiming it couldn't be located in the catalog must
    be stripped and replaced with a grounded card confirmation."""
    from app.features.ai.grounding import align_text_with_cards

    cards = [(46, "Sky Deck Garden Cafe and Restaurant")]
    reply = (
        "I couldn't locate Sky Deck Garden Cafe and Restaurant in our catalog, "
        "so I can't add it right now. Would you like to browse the available "
        "cafe/restaurant spots (including any Sky Deck if it's listed)? "
        "Also, how many people are joining?"
    )
    cleaned = align_text_with_cards(
        reply,
        cards=cards,
        allowed_ids={46},
        catalog=cards,
        origin_label="Panabo",
    )
    assert "couldn't locate" not in cleaned.lower()
    assert "if it's listed" not in cleaned.lower()
    assert "Sky Deck Garden Cafe and Restaurant" in cleaned
    assert "tap + add" in cleaned.lower()


def test_align_text_with_cards_replaces_no_data_answer_when_cards_present() -> None:
    """When nearby catalog cards are attached, never reply with NO_DATA_ANSWER refusal."""
    from app.features.ai.grounding import NO_DATA_ANSWER, align_text_with_cards

    cards = [
        (42, "Sky Deck Garden Cafe and Restaurant"),
        (43, "Tagum Historical and Cultural Center"),
    ]
    cleaned = align_text_with_cards(
        NO_DATA_ANSWER,
        cards=cards,
        allowed_ids={42, 43},
        catalog=cards,
        origin_label="Panabo",
    )
    assert NO_DATA_ANSWER not in cleaned
    assert "Sky Deck Garden Cafe and Restaurant" in cleaned
    assert "Tagum Historical and Cultural Center" in cleaned


def test_strip_missing_catalog_claims_prevents_sky_deck_auto_add_contradiction() -> None:
    """Partial-name auto-add ('sky deck') must strip 'don't have a record' prose."""
    from app.features.ai.grounding import strip_missing_catalog_claims

    llm_reply = (
        'I don\'t have a record for "Sky Deck" in the catalog, '
        "but I can show you a few cafes and restaurants in the area.\n\n"
        "How many people are joining?"
    )
    cleaned = strip_missing_catalog_claims(llm_reply)
    assert "don't have a record" not in cleaned.lower()
    assert "How many people are joining?" in cleaned


def test_ground_trip_draft_preserves_estimated_cost_overnight_fee_and_budget() -> None:
    from decimal import Decimal
    from app.features.ai.grounding import FIGURE_NOTE, NO_DATA_ANSWER

    dest_a = SimpleNamespace(
        destination_id=1,
        name="Eden Nature Park",
        category="nature",
        location="Toril, Davao City",
        district="Toril",
        lat=7.0321,
        lng=125.4391,
        island_group="mainland",
        stay_duration_type="half_day",
        operating_hours="8:00 AM - 5:00 PM",
        entrance_fee=None,
        overnight_fee="₱1,800",
        estimated_cost=Decimal("650.00"),
        estimated_travel_time="45 minutes from downtown",
        how_to_get_there=None,
        travel_notes=None,
        description="Mountain resort.",
    )
    draft = {
        "reply": (
            "Your ₱5,000 budget fits Eden Nature Park (~₱650 day estimate, ₱1,800 overnight, "
            "open 8:00 AM - 5:00 PM, about 45 minutes from downtown). "
            "A VIP helicopter transfer costs ₱9,999."
        ),
        "should_create_itinerary": True,
        "days": [
            {
                "day": 1,
                "title": "Day 1",
                "summary": "Toril",
                "activities": [
                    {
                        "time": "09:00 AM",
                        "title": "Eden Nature Park",
                        "description": "Day pass estimate is ₱650 and overnight rooms start at ₱1,800.",
                        "destination_id": 1,
                        "category": "sightseeing",
                    },
                ],
            }
        ],
    }
    grounded = _ground_trip_draft(
        draft, [dest_a], request_text="Plan a 2-day Davao trip under ₱5,000",
    )
    assert FIGURE_NOTE not in grounded["reply"]
    assert NO_DATA_ANSWER not in grounded["reply"]
    assert "₱5,000" in grounded["reply"]
    assert "₱650" in grounded["reply"]
    assert "₱1,800" in grounded["reply"]
    assert "45 minutes" in grounded["reply"]
    assert "₱9,999" not in grounded["reply"]
    assert "₱650" in grounded["days"][0]["activities"][0]["description"]


def test_audit_catalog_gaps_counts_missing_fields() -> None:
    from decimal import Decimal
    from scripts.audit_catalog_gaps import compute_catalog_gap_report

    destinations = [
        SimpleNamespace(
            destination_id=1, name="Spot A", category="park", is_active=True,
            lat=7.0, lng=125.5, operating_hours="8 AM - 5 PM",
            entrance_fee="₱100", overnight_fee=None, estimated_cost=Decimal("200"),
            how_to_get_there="Take bus", estimated_travel_time="30 mins",
            typical_visit_min_minutes=90,
        ),
        SimpleNamespace(
            destination_id=2, name="Spot B", category="beach", is_active=True,
            lat=7.1, lng=125.6, operating_hours=None,
            entrance_fee=None, overnight_fee=None, estimated_cost=Decimal("0"),
            how_to_get_there=None, estimated_travel_time=None,
            typical_visit_min_minutes=None,
        ),
    ]
    report = compute_catalog_gap_report(
        destinations=destinations,
        accommodation_rows=[],
        transportation_rows=[SimpleNamespace(destination_id=1, is_available=True)],
        price_dest_ids=set(),
        activity_dest_ids=set(),
        hours_dest_ids=set(),
    )
    assert report["counts"]["active_destinations"] == 2
    assert report["counts"]["with_any_cost"] == 1
    assert [row["id"] for row in report["missing_fee_and_cost"]] == [2]
    assert [row["id"] for row in report["missing_hours"]] == [2]
    assert [row["id"] for row in report["missing_transport"]] == [2]


def test_backfill_catalog_gaps_corridors_and_non_clobbering_patches() -> None:
    from decimal import Decimal
    from scripts.backfill_catalog_gaps import (
        DESTINATION_FIELD_PATCHES,
        _apply_patch_to_destination,
        derive_corridor_transportation,
        load_regional_routes,
    )

    routes = load_regional_routes()
    samal = SimpleNamespace(
        destination_id=85,
        name="Hagimit Falls",
        district="Davao del Norte",
        location="Peñaplata, Island Garden City of Samal",
        island_group="samal",
    )
    corridor = derive_corridor_transportation(samal, routes)
    assert corridor is not None
    assert corridor["transport_mode"] == "public_transport"
    assert corridor["price"] == Decimal("20")
    assert corridor["charging_unit"] == "per_person"

    dest_35 = SimpleNamespace(
        destination_id=35,
        name="Bukid Amara",
        entrance_fee="Existing custom rate",
        overnight_fee=None,
        estimated_cost=Decimal("0"),
        operating_hours="Mo-Su 08:00-17:30",
        open_24_hours=False,
    )
    changed = _apply_patch_to_destination(dest_35, DESTINATION_FIELD_PATCHES[35])
    assert dest_35.entrance_fee == "Existing custom rate"  # Never clobber existing
    assert dest_35.estimated_cost == Decimal("150.00")
    assert changed == ["estimated_cost"]


def test_davao_verified_facts_schema_and_evidence() -> None:
    """Every curated entry validates against API schemas and cites an HTTP(S) source."""
    from app.features.destinations.schemas import (
        DestinationActivitiesUpdate,
        DestinationHoursUpdate,
        DestinationPricesUpdate,
        DestinationUpdate,
    )
    from scripts.enrich_catalog_evidence import load_facts

    facts = load_facts()
    assert len(facts) >= 100
    for did, row in facts.items():
        src = (row.get("source_url") or "").strip()
        assert src.startswith(("http://", "https://")), f"Destination {did} missing source_url"
        patch = row.get("patch_fields") or {}
        if patch:
            DestinationUpdate.model_validate(patch)
        if row.get("hours_payload"):
            DestinationHoursUpdate.model_validate(row["hours_payload"])
        if row.get("prices_payload"):
            DestinationPricesUpdate.model_validate(row["prices_payload"])
        if row.get("activities_payload"):
            DestinationActivitiesUpdate.model_validate(row["activities_payload"])


def test_enrich_catalog_evidence_dry_run_apply_and_idempotency() -> None:
    import asyncio
    from decimal import Decimal
    from sqlalchemy import event, select
    from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine
    from sqlalchemy.pool import StaticPool

    from app.db.base import Base, import_model_modules
    from app.features.destinations.models import Destination, DestinationActivity, DestinationHours, DestinationPrice
    from scripts.enrich_catalog_evidence import load_facts, run_enrichment
    from tests.conftest import register_sqlite_spatial_functions

    async def _run() -> None:
        import_model_modules()
        engine = create_async_engine(
            "sqlite+aiosqlite://",
            connect_args={"check_same_thread": False},
            poolclass=StaticPool,
        )
        event.listen(engine.sync_engine, "connect", register_sqlite_spatial_functions)
        async with engine.begin() as conn:
            await conn.run_sync(Base.metadata.create_all)
        SessionLocal = async_sessionmaker(bind=engine, expire_on_commit=False, autoflush=False)

        facts = load_facts()
        sample_facts = {"38": facts["38"], "12": facts["12"]}

        async with SessionLocal() as session:
            session.add_all([
                Destination(
                    destination_id=38,
                    name="Bemwa Farm",
                    lat=7.46,
                    lng=125.25,
                    category="farm",
                    entrance_fee="Existing custom rate",  # Must NOT be clobbered
                    operating_hours="Mo-Su 06:00-18:00",
                    activities="strawberry picking, farm coffee",
                    estimated_cost=None,
                    is_active=True,
                ),
                Destination(
                    destination_id=12,
                    name="Tudaya Falls",
                    lat=6.92,
                    lng=125.35,
                    category="waterfall",
                    description="Sariwang hangin at dalampasigan",  # Forced factual fix
                    operating_hours="Nighttime visits",
                    is_active=True,
                ),
            ])
            await session.commit()

        # 1. Dry run reports planned writes without persisting to DB.
        async with SessionLocal() as session:
            dry = await run_enrichment(session, facts=sample_facts, apply=False)
            assert dry.scalar_updated == 2
            assert dry.prices_written == 1
            assert dry.activities_written == 2
        async with SessionLocal() as session:
            d38 = await session.get(Destination, 38)
            assert d38 is not None
            assert d38.difficulty_level is None
            assert d38.estimated_cost is None

        # 2. Apply persists curated gaps without clobbering existing fields.
        async with SessionLocal() as session:
            applied = await run_enrichment(session, facts=sample_facts, apply=True)
            assert applied.scalar_updated == 2
            assert applied.prices_written == 1
            assert applied.activities_written == 2
        async with SessionLocal() as session:
            d38 = await session.get(Destination, 38)
            d12 = await session.get(Destination, 12)
            assert d38 is not None and d12 is not None
            assert d38.entrance_fee == "Existing custom rate"  # Preserved!
            assert d38.estimated_cost == Decimal("50.00")
            assert d38.difficulty_level == "easy"
            assert d12.operating_hours != "Nighttime visits"
            assert "waterfall" in (d12.description or "").lower()
            prices = (await session.execute(select(DestinationPrice))).scalars().all()
            acts = (await session.execute(select(DestinationActivity))).scalars().all()
            assert len(prices) == 1
            assert len(acts) >= 2

        # 3. Second run (idempotency) makes zero updates.
        async with SessionLocal() as session:
            rerun = await run_enrichment(session, facts=sample_facts, apply=False)
            assert rerun.scalar_updated == 0
            assert rerun.hours_written == 0
            assert rerun.prices_written == 0
            assert rerun.activities_written == 0

        await engine.dispose()

    asyncio.run(_run())
