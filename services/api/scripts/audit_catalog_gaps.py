r"""Audit active catalog completeness and print actionable data gaps.

Run from services/api or repository root:
    .\.venv\Scripts\python.exe -m scripts.audit_catalog_gaps
"""

from __future__ import annotations

import argparse
import asyncio
import json
import sys
from pathlib import Path
from typing import Any

from sqlalchemy import select

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from app.db.session import get_sessionmaker  # noqa: E402
from app.features.accommodations.models import Accommodation  # noqa: E402
from app.features.commute.models import CommuteRoute  # noqa: E402
from app.features.destinations.models import (  # noqa: E402
    Destination,
    DestinationActivity,
    DestinationHours,
    DestinationPrice,
)
from app.features.transportations.models import Transportation  # noqa: E402


def _has_text(value: str | None) -> bool:
    return bool(value and value.strip())


def compute_catalog_gap_report(
    *,
    destinations: list[Destination],
    accommodation_rows: list[Accommodation],
    transportation_rows: list[Transportation],
    price_dest_ids: set[int],
    activity_dest_ids: set[int],
    hours_dest_ids: set[int],
    commute_dest_ids: set[int] | None = None,
) -> dict[str, Any]:
    """Summarize field completeness and exact missing destination IDs."""
    active = [d for d in destinations if d.is_active]
    commute_ids = commute_dest_ids or set()
    acc_dest_ids = {row.destination_id for row in accommodation_rows if row.is_available}
    tr_dest_ids = {row.destination_id for row in transportation_rows if row.is_available}

    missing_fee_and_cost: list[dict[str, Any]] = []
    missing_hours: list[dict[str, Any]] = []
    missing_transport: list[dict[str, Any]] = []

    counts = {
        "total_destinations": len(destinations),
        "active_destinations": len(active),
        "with_coords": 0,
        "with_operating_hours": 0,
        "with_estimated_cost": 0,
        "with_entrance_fee": 0,
        "with_overnight_fee": 0,
        "with_any_cost": 0,
        "with_how_to_get_there": 0,
        "with_est_travel_time": 0,
        "with_visit_mins": 0,
        "with_activities": 0,
        "with_difficulty": 0,
        "with_stay_duration": 0,
        "with_crowd_level": 0,
        "with_transport_accessibility": 0,
        "with_operating_status": 0,
        "with_budget_class": 0,
        "destinations_with_hours": 0,
        "destinations_with_prices": 0,
        "destinations_with_activities": 0,
        "destinations_with_commutes": 0,
        "accommodation_rows": sum(1 for r in accommodation_rows if r.is_available),
        "destinations_with_accommodations": len(acc_dest_ids),
        "transportation_rows": sum(1 for r in transportation_rows if r.is_available),
        "destinations_with_transportations": len(tr_dest_ids),
        "destinations_with_structured_prices": len(price_dest_ids),
        "destinations_with_structured_activities": len(activity_dest_ids),
        "destinations_with_structured_hours": len(hours_dest_ids),
    }

    for dest in active:
        did = dest.destination_id
        if dest.lat is not None and dest.lng is not None:
            counts["with_coords"] += 1
        has_hours = _has_text(dest.operating_hours) or bool(getattr(dest, "open_24_hours", False)) or did in hours_dest_ids
        if has_hours:
            counts["with_operating_hours"] += 1
        else:
            missing_hours.append({"id": did, "name": dest.name, "category": dest.category})

        has_est_cost = dest.estimated_cost is not None and dest.estimated_cost > 0
        has_fee = _has_text(dest.entrance_fee)
        has_overnight = _has_text(dest.overnight_fee)
        if has_est_cost:
            counts["with_estimated_cost"] += 1
        if has_fee:
            counts["with_entrance_fee"] += 1
        if has_overnight:
            counts["with_overnight_fee"] += 1
        if has_est_cost or has_fee or has_overnight or did in price_dest_ids or did in acc_dest_ids:
            counts["with_any_cost"] += 1
        else:
            missing_fee_and_cost.append({"id": did, "name": dest.name, "category": dest.category})

        if _has_text(dest.how_to_get_there):
            counts["with_how_to_get_there"] += 1
        if _has_text(dest.estimated_travel_time):
            counts["with_est_travel_time"] += 1
        if dest.typical_visit_min_minutes is not None:
            counts["with_visit_mins"] += 1
        if _has_text(getattr(dest, "activities", None)):
            counts["with_activities"] += 1
        if _has_text(getattr(dest, "difficulty_level", None)):
            counts["with_difficulty"] += 1
        if _has_text(getattr(dest, "stay_duration_type", None)):
            counts["with_stay_duration"] += 1
        if _has_text(getattr(dest, "crowd_level", None)):
            counts["with_crowd_level"] += 1
        if _has_text(getattr(dest, "transport_accessibility", None)):
            counts["with_transport_accessibility"] += 1
        if _has_text(getattr(dest, "operating_status", None)):
            counts["with_operating_status"] += 1
        if _has_text(getattr(dest, "budget_class", None)):
            counts["with_budget_class"] += 1
        if did in hours_dest_ids or getattr(dest, "open_24_hours", None) is True:
            counts["destinations_with_hours"] += 1
        if did in price_dest_ids:
            counts["destinations_with_prices"] += 1
        if did in activity_dest_ids:
            counts["destinations_with_activities"] += 1
        if did in commute_ids:
            counts["destinations_with_commutes"] += 1
        if did not in tr_dest_ids:
            missing_transport.append({"id": did, "name": dest.name, "category": dest.category})

    return {
        "counts": counts,
        "missing_fee_and_cost": missing_fee_and_cost,
        "missing_hours": missing_hours,
        "missing_transport": missing_transport,
    }


async def run_audit() -> dict[str, Any]:
    sessionmaker = get_sessionmaker()
    async with sessionmaker() as session:
        destinations = list(
            (await session.execute(select(Destination).order_by(Destination.destination_id)))
            .scalars()
            .all()
        )
        accommodations = list((await session.execute(select(Accommodation))).scalars().all())
        transportations = list((await session.execute(select(Transportation))).scalars().all())
        price_dest_ids = set(
            (await session.execute(select(DestinationPrice.destination_id).distinct())).scalars().all()
        )
        activity_dest_ids = set(
            (await session.execute(select(DestinationActivity.destination_id).distinct())).scalars().all()
        )
        hours_dest_ids = set(
            (await session.execute(select(DestinationHours.destination_id).distinct())).scalars().all()
        )
        commute_dest_ids = set(
            (
                await session.execute(
                    select(CommuteRoute.destination_id)
                    .where(CommuteRoute.is_active == True)  # noqa: E712
                    .distinct()
                )
            )
            .scalars()
            .all()
        )
    return compute_catalog_gap_report(
        destinations=destinations,
        accommodation_rows=accommodations,
        transportation_rows=transportations,
        price_dest_ids=price_dest_ids,
        activity_dest_ids=activity_dest_ids,
        hours_dest_ids=hours_dest_ids,
        commute_dest_ids=commute_dest_ids,
    )


def _format_text_report(report: dict[str, Any]) -> str:
    c = report["counts"]
    n = max(1, c["active_destinations"])
    lines = [
        f"Active destinations: {c['active_destinations']} / {c['total_destinations']} total",
        f"- Coords:               {c['with_coords']}/{n} ({round(c['with_coords'] * 100 / n)}%)",
        f"- Operating hours:      {c['with_operating_hours']}/{n} ({round(c['with_operating_hours'] * 100 / n)}%)",
        f"- Any cost signal:      {c['with_any_cost']}/{n} ({round(c['with_any_cost'] * 100 / n)}%)",
        f"- Entrance fee:         {c['with_entrance_fee']}/{n} ({round(c['with_entrance_fee'] * 100 / n)}%)",
        f"- Overnight fee:        {c['with_overnight_fee']}/{n} ({round(c['with_overnight_fee'] * 100 / n)}%)",
        f"- Estimated cost > 0:   {c['with_estimated_cost']}/{n} ({round(c['with_estimated_cost'] * 100 / n)}%)",
        f"- Accommodations:       {c['accommodation_rows']} rows across {c['destinations_with_accommodations']}/{n} destinations",
        f"- Transportations:      {c['transportation_rows']} rows across {c['destinations_with_transportations']}/{n} destinations",
        f"- How to get there:     {c['with_how_to_get_there']}/{n} ({round(c['with_how_to_get_there'] * 100 / n)}%)",
        f"- Est. travel time txt: {c['with_est_travel_time']}/{n} ({round(c['with_est_travel_time'] * 100 / n)}%)",
        f"- Visit min minutes:    {c['with_visit_mins']}/{n} ({round(c['with_visit_mins'] * 100 / n)}%)",
        f"- Activities text:      {c['with_activities']}/{n} ({round(c['with_activities'] * 100 / n)}%)",
        f"- Difficulty level:     {c['with_difficulty']}/{n} ({round(c['with_difficulty'] * 100 / n)}%)",
        f"- Stay duration type:   {c['with_stay_duration']}/{n} ({round(c['with_stay_duration'] * 100 / n)}%)",
        f"- Crowd level:          {c['with_crowd_level']}/{n} ({round(c['with_crowd_level'] * 100 / n)}%)",
        f"- Transport access:     {c['with_transport_accessibility']}/{n} ({round(c['with_transport_accessibility'] * 100 / n)}%)",
        f"- Operating status:     {c['with_operating_status']}/{n} ({round(c['with_operating_status'] * 100 / n)}%)",
        f"- Budget class:         {c['with_budget_class']}/{n} ({round(c['with_budget_class'] * 100 / n)}%)",
        f"- Structured hours:     {c['destinations_with_hours']}/{n} ({round(c['destinations_with_hours'] * 100 / n)}%)",
        f"- Structured prices:    {c['destinations_with_prices']}/{n} ({round(c['destinations_with_prices'] * 100 / n)}%)",
        f"- Structured acts:      {c['destinations_with_activities']}/{n} ({round(c['destinations_with_activities'] * 100 / n)}%)",
        f"- Verified commutes:    {c['destinations_with_commutes']}/{n} ({round(c['destinations_with_commutes'] * 100 / n)}%)",
        "",
        f"Missing fee & estimated_cost ({len(report['missing_fee_and_cost'])}):",
        *[f"  [{row['id']}] {row['name']} ({row['category'] or '-'})" for row in report["missing_fee_and_cost"]],
        "",
        f"Missing operating hours ({len(report['missing_hours'])}):",
        *[f"  [{row['id']}] {row['name']} ({row['category'] or '-'})" for row in report["missing_hours"]],
        "",
        f"Missing curated transportations count: {len(report['missing_transport'])}",
    ]
    return "\n".join(lines)


def main() -> None:
    parser = argparse.ArgumentParser(description="Audit active catalog completeness and data gaps.")
    parser.add_argument("--json", action="store_true", help="Print JSON instead of summary text.")
    args = parser.parse_args()
    report = asyncio.run(run_audit())
    if args.json:
        print(json.dumps(report, indent=2))
    else:
        print(_format_text_report(report))


if __name__ == "__main__":
    main()
