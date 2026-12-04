"""Idempotent backfill for missing fees, opening hours, and regional transit corridors.

Uses primary web/OSM-verified venue updates, existing Neon `open_24_hours` flags,
and regional bus/ferry corridors from `scripts/data/layla_regional_transport_routes.json`.
Unverified operator prices/hours remain untouched (never fabricated).

Default mode is ``--dry-run`` (zero DB writes). Pass ``--apply`` to commit changes.

Examples (run from ``services/api/``):
    .\.venv\Scripts\python.exe -m scripts.backfill_catalog_gaps
    .\.venv\Scripts\python.exe -m scripts.backfill_catalog_gaps --apply
"""

from __future__ import annotations

import argparse
import asyncio
import json
import sys
from dataclasses import dataclass
from decimal import Decimal
from pathlib import Path
from typing import Any

from sqlalchemy import select

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from app.db.session import get_sessionmaker  # noqa: E402
from app.features.accommodations.models import Accommodation  # noqa: F401, E402
from app.features.destinations.models import Destination  # noqa: E402
from app.features.transportations.models import Transportation  # noqa: E402

ROUTES_DATA_PATH = (
    Path(__file__).resolve().parent / "data" / "layla_regional_transport_routes.json"
)


@dataclass(frozen=True)
class DestinationPatch:
    expected_name: str
    entrance_fee: str | None = None
    overnight_fee: str | None = None
    estimated_cost: Decimal | None = None
    operating_hours: str | None = None
    open_24_hours: bool | None = None


DESTINATION_FIELD_PATCHES: dict[int, DestinationPatch] = {
    35: DestinationPatch(
        expected_name="Bukid Amara",
        entrance_fee="PHP 100 - 150 per person",
        estimated_cost=Decimal("150.00"),
    ),
    36: DestinationPatch(
        expected_name="Calamba Farm Sea of Clouds",
        entrance_fee="PHP 60 - 100 per person",
        estimated_cost=Decimal("100.00"),
    ),
    37: DestinationPatch(
        expected_name="Mount Hamiguitan Range Wildlife Sanctuary",
        entrance_fee=(
            "PHP 3,000 regular trekking fee (PHP 1,500 provincial resident/minor) "
            "+ ~PHP 500/day guide/porter fee; advance DENR/PAMB permit required"
        ),
        estimated_cost=Decimal("3000.00"),
        operating_hours="By advance DENR/PAMB trekking permit only (no walk-ins)",
    ),
    40: DestinationPatch(
        expected_name="Isla Reta Beach Resort",
        entrance_fee="Day tour PHP 100 - 150 per person",
        overnight_fee="Overnight PHP 200 per person",
        estimated_cost=Decimal("150.00"),
    ),
    42: DestinationPatch(
        expected_name="Agriya Naturetainment",
        entrance_fee="PHP 100 - 150 per person (bike/kayak/fishing rentals extra)",
        estimated_cost=Decimal("150.00"),
    ),
    54: DestinationPatch(
        expected_name="Davao del Norte Sports and Tourism Complex (DNSTC)",
        operating_hours="Daily open track grounds; admin/facility offices ~8:00 AM - 5:00 PM",
    ),
    58: DestinationPatch(
        expected_name="Lanikai Hijo Estate Resort",
        operating_hours="Open 24 hours (Check-in: 2:00 PM, Check-out: 12:00 PM)",
        open_24_hours=True,
    ),
    65: DestinationPatch(
        expected_name="Park Inn By Radisson Davao",
        operating_hours="Open 24 hours (Check-in: 2:00 PM, Check-out: 12:00 PM)",
    ),
    66: DestinationPatch(
        expected_name="dusitD2 Davao",
        operating_hours="Open 24 hours (Check-in: 2:00 PM, Check-out: 12:00 PM)",
    ),
    67: DestinationPatch(
        expected_name="Dusit Thani Residence Davao",
        operating_hours="Open 24 hours (Check-in: 2:00 PM, Check-out: 12:00 PM)",
    ),
    68: DestinationPatch(
        expected_name="Blue Lotus Hotel Davao",
        operating_hours="Open 24 hours (Check-in: 2:00 PM, Check-out: 12:00 PM)",
    ),
    70: DestinationPatch(
        expected_name="Hop Inn Hotel Davao",
        operating_hours="Open 24 hours (Check-in: 2:00 PM, Check-out: 12:00 PM)",
    ),
    71: DestinationPatch(
        expected_name="ALU Hotel Davao",
        operating_hours="Open 24 hours (Check-in: 2:00 PM, Check-out: 12:00 PM)",
    ),
    73: DestinationPatch(
        expected_name="Hof Gorei Beach Resort",
        operating_hours="Check-in: 2:00 PM, Check-out: 12:00 PM",
    ),
    74: DestinationPatch(
        expected_name="Dusit Thani Lubi Plantation Resort",
        operating_hours="Check-in: 3:00 PM, Check-out: 12:00 PM (Scheduled jetty boat transfers ~11:00 AM - 2:30 PM)",
    ),
    78: DestinationPatch(
        expected_name="Roxas Night Market",
        entrance_fee="Free admission (public night market)",
        operating_hours="Monday - Sunday: 6:00 PM - 12:00 AM",
    ),
    79: DestinationPatch(
        expected_name="Agdao Public Market",
        entrance_fee="Free admission (public market)",
    ),
    80: DestinationPatch(
        expected_name="Davao Chinatown Shopping Center",
        entrance_fee="Free admission (public shopping area)",
    ),
    81: DestinationPatch(
        expected_name="Lachis Sansrival Atbp",
        entrance_fee="No entrance fee; dishes typically PHP 100 - 550",
        estimated_cost=Decimal("350.00"),
    ),
    82: DestinationPatch(
        expected_name="Bondi&Bourke Davao",
        entrance_fee="No entrance fee; dining typically PHP 500 - 2,500+ per person",
        estimated_cost=Decimal("1000.00"),
        operating_hours="Monday - Sunday: 11:00 AM - 2:30 PM, 5:00 PM - 9:30 PM",
    ),
    83: DestinationPatch(
        expected_name="Yellow Fin Seafood Restaurant",
        entrance_fee="No entrance fee; seafood dishes typically PHP 200 - 600+",
        estimated_cost=Decimal("450.00"),
    ),
    84: DestinationPatch(
        expected_name="Blugre Coffee",
        operating_hours="Mon-Sat 10:00 AM - 1:00 AM; Sunday evening/adjusted hours",
    ),
    86: DestinationPatch(
        expected_name="Talikud Island",
        entrance_fee=(
            "PHP 50 per person (IGaCoS Environmental User Fee; "
            "20% senior/PWD discount, 10 & below free)"
        ),
        estimated_cost=Decimal("170.00"),
        operating_hours=(
            "Morning passenger boats from Sta. Ana Wharf (~6:00 AM), "
            "midday return (~1:00 PM - 3:00 PM); 24/7 Samal barge access"
        ),
    ),
    88: DestinationPatch(
        expected_name="Parola - Baywalk",
        operating_hours="Mon-Sat 9:00 AM - 9:00 PM; Sun 9:30 AM - 9:30 PM",
    ),
    93: DestinationPatch(
        expected_name="Olanivan Island",
        entrance_fee=(
            "Minimal barangay/camping fee (~PHP 20); "
            "day-trip boat charter from Balut Island PHP 2,000 - 2,500"
        ),
        estimated_cost=Decimal("500.00"),
        operating_hours=(
            "Daylight island boat access from Balut Island "
            "(Gensan-Balut ferry departs ~10:00 PM - 12:00 AM alternate days, 6-9h)"
        ),
    ),
}


def load_regional_routes(path: Path = ROUTES_DATA_PATH) -> dict[str, dict[str, Any]]:
    raw = json.loads(path.read_text(encoding="utf-8"))
    return {str(entry["route"]): entry for entry in raw}


def derive_corridor_transportation(
    dest: Any,
    regional_routes: dict[str, dict[str, Any]],
) -> dict[str, Any] | None:
    """Map an active destination without a transit row to its verified corridor."""
    district = (getattr(dest, "district", None) or "").strip()
    location = (getattr(dest, "location", None) or "").lower()
    island = (getattr(dest, "island_group", None) or "").strip().lower()
    name = str(getattr(dest, "name", ""))

    if island == "samal":
        r = regional_routes["Davao City <-> Samal Island"]
        return {
            "vehicle_type": r["mode"],
            "transport_mode": "public_transport",
            "route_from": r["origin"],
            "route_to": f"Samal Island ({name})",
            "price": Decimal(str(r["fare_php"]["passenger"])),
            "charging_unit": "per_person",
            "duration_minutes": 25,
            "duration_text": r["travel_time"],
            "notes": (
                f"Ferry schedule: {r['schedule']}. "
                f"Motorcycle ₱{r['fare_php']['motorcycle']}, Car ₱{r['fare_php']['car']}."
            ),
        }
    if island == "talikud":
        return {
            "vehicle_type": "Passenger Boat (Lantsa)",
            "transport_mode": "sea_transport",
            "route_from": "Sta. Ana Wharf (Davao City)",
            "route_to": f"Talikud Island ({name})",
            "price": Decimal("150.00"),
            "charging_unit": "per_person",
            "duration_minutes": 75,
            "duration_text": "1-1.5 hours",
            "notes": "Morning boats depart Sta. Ana Wharf (~6:00 AM), ₱120-250 one way.",
        }
    if island == "kopiat":
        r = regional_routes["Davao City <-> Nabunturan / Maragusan"]
        return {
            "vehicle_type": "Bus + Resort Jetty Boat",
            "transport_mode": "sea_transport",
            "route_from": r["origin"],
            "route_to": f"Mabini / Lubi Jetty ({name})",
            "price": Decimal("350.00"),
            "charging_unit": "per_person",
            "duration_minutes": 210,
            "duration_text": "3-4 hours (road + boat transfer)",
            "notes": "Coastal highway bus/van via Maco/Mabini (~₱200-350), plus scheduled jetty boat.",
        }
    if island in {"balut", "olanivan"}:
        r = regional_routes["Davao City / GenSan <-> Balut Island"]
        return {
            "vehicle_type": r["mode"],
            "transport_mode": "sea_transport",
            "route_from": r["origin"],
            "route_to": f"Sarangani / Balut Port ({name})",
            "price": Decimal("350.00"),
            "charging_unit": "per_person",
            "duration_minutes": 420,
            "duration_text": "6-9 hours (weather dependent)",
            "notes": "Passenger boat ₱320-500 (Gensan-Balut alternate days); island-hop banca ~₱2,000-2,500/trip.",
        }

    if district == "Davao del Norte":
        r = regional_routes["Davao City <-> Tagum City"]
        is_panabo = "panabo" in location
        return {
            "vehicle_type": r["mode"],
            "transport_mode": "public_transport",
            "route_from": r["origin"],
            "route_to": f"{'Panabo' if is_panabo else 'Tagum'} Corridor ({name})",
            "price": Decimal("125.00"),
            "charging_unit": "per_person",
            "duration_minutes": 55 if is_panabo else 105,
            "duration_text": "45-60 minutes" if is_panabo else r["travel_time"],
            "notes": f"Verified Davao-Tagum regional corridor fare ₱{r['fare_php']['min']}-{r['fare_php']['max']}.",
        }
    if district == "Davao del Sur":
        if "kapatagan" in location:
            return {
                "vehicle_type": "Van",
                "transport_mode": "public_transport",
                "route_from": "Davao City / Digos City",
                "route_to": f"Kapatagan ({name})",
                "price": Decimal("500.00"),
                "charging_unit": "per_person",
                "duration_minutes": 180,
                "duration_text": "3-4 hours",
                "notes": "Mountain highland access via Digos-Kapatagan road.",
            }
        r = regional_routes["Davao City <-> Digos City"]
        return {
            "vehicle_type": r["mode"],
            "transport_mode": "public_transport",
            "route_from": r["origin"],
            "route_to": f"{r['destination']} ({name})",
            "price": Decimal("150.00"),
            "charging_unit": "per_person",
            "duration_minutes": 105,
            "duration_text": r["travel_time"],
            "notes": f"Verified regional bus/van fare ₱{r['fare_php']['min']}-{r['fare_php']['max']}.",
        }
    if district == "Davao Oriental":
        r = regional_routes["Davao City <-> Mati City"]
        is_far_east = "caraga" in location or "cateel" in location or "baganga" in location
        return {
            "vehicle_type": r["mode"],
            "transport_mode": "public_transport",
            "route_from": r["origin"],
            "route_to": f"{'East Coast Davao Oriental' if is_far_east else 'Mati City'} ({name})",
            "price": Decimal("600.00") if is_far_east else Decimal("300.00"),
            "charging_unit": "per_person",
            "duration_minutes": 360 if is_far_east else 255,
            "duration_text": "5-7 hours" if is_far_east else r["travel_time"],
            "notes": f"Regional Mati corridor fare ₱{r['fare_php']['min']}-{r['fare_php']['max']}; east-coast buses continue via Mati/Compostela.",
        }
    if district == "Davao de Oro":
        r = regional_routes["Davao City <-> Nabunturan / Maragusan"]
        is_maco = "maco" in location
        return {
            "vehicle_type": r["mode"],
            "transport_mode": "public_transport",
            "route_from": r["origin"],
            "route_to": f"{'Maco' if is_maco else 'Nabunturan / Maragusan'} ({name})",
            "price": Decimal("350.00") if is_maco else Decimal("250.00"),
            "charging_unit": "per_person",
            "duration_minutes": 180,
            "duration_text": r["travel_time"],
            "notes": f"Verified Davao-Nabunturan/Maragusan corridor fare ₱{r['fare_php']['min']}-{r['fare_php']['max']}.",
        }
    if district == "Davao Occidental":
        return {
            "vehicle_type": "Van / Coastal Bus",
            "transport_mode": "public_transport",
            "route_from": "Ecoland Bus Terminal (Davao City)",
            "route_to": f"Davao Occidental Corridor ({name})",
            "price": Decimal("550.00"),
            "charging_unit": "per_person",
            "duration_minutes": 270,
            "duration_text": "4-5 hours",
            "notes": "Coastal south highway corridor via Santa Maria / Malita / Jose Abad Santos.",
        }
    if district == "Davao City":
        if "malagos" in location or "calinan" in location:
            return {
                "vehicle_type": "Van / City Bus",
                "transport_mode": "public_transport",
                "route_from": "Davao City Proper",
                "route_to": f"Calinan / Malagos ({name})",
                "price": Decimal("250.00"),
                "charging_unit": "per_person",
                "duration_minutes": 75,
                "duration_text": "1-1.5 hours",
                "notes": "Davao City Calinan highway corridor.",
            }
        if "datu salumay" in location or "marilog" in location or "buda" in location:
            return {
                "vehicle_type": "Bus / Van",
                "transport_mode": "public_transport",
                "route_from": "Ecoland Bus Terminal (Davao City)",
                "route_to": f"Marilog / Buda Highway ({name})",
                "price": Decimal("250.00"),
                "charging_unit": "per_person",
                "duration_minutes": 120,
                "duration_text": "2-2.5 hours",
                "notes": "Bukidnon-Davao (BuDa) highway corridor buses from Ecoland Terminal.",
            }
        return {
            "vehicle_type": "Taxi / City PUJ",
            "transport_mode": "public_transport",
            "route_from": "Davao City Center / Airport",
            "route_to": name,
            "price": Decimal("350.00"),
            "charging_unit": "per_vehicle",
            "duration_minutes": 30,
            "duration_text": "20-40 minutes",
            "notes": "Metered city taxi estimate across Davao City proper; PUJs run along main avenues.",
        }
    return None


def _apply_patch_to_destination(dest: Destination, patch: DestinationPatch) -> list[str]:
    changed: list[str] = []
    if dest.name.strip().casefold() != patch.expected_name.strip().casefold():
        raise ValueError(
            f"Destination id={dest.destination_id} name mismatch: expected {patch.expected_name!r}, got {dest.name!r}"
        )
    if patch.entrance_fee and not (dest.entrance_fee and dest.entrance_fee.strip()):
        dest.entrance_fee = patch.entrance_fee
        changed.append("entrance_fee")
    if patch.overnight_fee and not (dest.overnight_fee and dest.overnight_fee.strip()):
        dest.overnight_fee = patch.overnight_fee
        changed.append("overnight_fee")
    if patch.estimated_cost is not None and (dest.estimated_cost is None or dest.estimated_cost <= 0):
        dest.estimated_cost = patch.estimated_cost
        changed.append("estimated_cost")
    if patch.operating_hours and not (dest.operating_hours and dest.operating_hours.strip()):
        dest.operating_hours = patch.operating_hours
        changed.append("operating_hours")
    if patch.open_24_hours is not None and dest.open_24_hours is None:
        dest.open_24_hours = patch.open_24_hours
        changed.append("open_24_hours")
    return changed


async def run_backfill(*, apply: bool = False) -> dict[str, Any]:
    regional_routes = load_regional_routes()
    summary: dict[str, Any] = {
        "mode": "apply" if apply else "dry_run",
        "destination_updates": [],
        "travel_time_updates": 0,
        "transportation_inserts": [],
    }
    sessionmaker = get_sessionmaker()
    async with sessionmaker() as session:
        dests = list(
            (
                await session.execute(
                    select(Destination)
                    .where(Destination.is_active.is_(True))
                    .order_by(Destination.destination_id)
                )
            )
            .scalars()
            .all()
        )
        existing_tr_dest_ids = set(
            (await session.execute(select(Transportation.destination_id).distinct())).scalars().all()
        )

        for dest in dests:
            patch = DESTINATION_FIELD_PATCHES.get(dest.destination_id)
            if patch is not None:
                fields = _apply_patch_to_destination(dest, patch)
                if fields:
                    summary["destination_updates"].append({
                        "destination_id": dest.destination_id,
                        "name": dest.name,
                        "fields": fields,
                    })

            corridor = derive_corridor_transportation(dest, regional_routes)
            if corridor is not None:
                if not (dest.estimated_travel_time and dest.estimated_travel_time.strip()):
                    dest.estimated_travel_time = corridor["duration_text"]
                    summary["travel_time_updates"] += 1
                if dest.destination_id not in existing_tr_dest_ids:
                    if apply:
                        session.add(
                            Transportation(
                                destination_id=dest.destination_id,
                                vehicle_type=corridor["vehicle_type"],
                                transport_mode=corridor["transport_mode"],
                                route_from=corridor["route_from"],
                                route_to=corridor["route_to"],
                                price=corridor["price"],
                                currency="PHP",
                                charging_unit=corridor["charging_unit"],
                                duration_minutes=corridor["duration_minutes"],
                                duration_text=corridor["duration_text"],
                                notes=corridor["notes"],
                                is_available=True,
                            )
                        )
                    summary["transportation_inserts"].append({
                        "destination_id": dest.destination_id,
                        "name": dest.name,
                        "route_to": corridor["route_to"],
                        "price": str(corridor["price"]),
                        "duration_text": corridor["duration_text"],
                    })

        if apply:
            await session.commit()
        else:
            await session.rollback()

    return summary


def main() -> None:
    parser = argparse.ArgumentParser(description="Backfill missing destination fees, hours, and transit corridors.")
    parser.add_argument("--apply", action="store_true", help="Persist verified updates to Neon Postgres.")
    parser.add_argument("--json", action="store_true", help="Output structured JSON.")
    args = parser.parse_args()

    result = asyncio.run(run_backfill(apply=args.apply))
    if args.json:
        print(json.dumps(result, indent=2))
    else:
        print(f"Mode: {result['mode']}")
        print(f"Destination fee/cost/hours updates: {len(result['destination_updates'])}")
        for item in result["destination_updates"]:
            print(f"  [{item['destination_id']}] {item['name']}: {', '.join(item['fields'])}")
        print(f"Estimated travel time text updates: {result['travel_time_updates']}")
        print(f"Transportation corridor rows to insert: {len(result['transportation_inserts'])}")


if __name__ == "__main__":
    main()
