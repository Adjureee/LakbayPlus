"""Idempotent, evidence-grounded enrichment CLI for Davao catalog completeness.

Loads curated facts from ``scripts/data/davao_verified_facts.json`` (built strictly
from verified DB records, OpenStreetMap tags, Wikipedia articles, LGU portals, and
official operator sites — never inventing unconfirmed figures or schedules).

All writes are validated through Pydantic schemas (`DestinationUpdate`,
`DestinationHoursUpdate`, `DestinationPricesUpdate`, `DestinationActivitiesUpdate`)
and reuse `DestinationRepository` inside one atomic transaction.

Default mode is ``--dry-run`` (zero DB writes). Pass ``--apply`` to commit changes.

Examples (run from ``services/api/``):
    .\\.venv\\Scripts\\python.exe -m scripts.enrich_catalog_evidence
    .\\.venv\\Scripts\\python.exe -m scripts.enrich_catalog_evidence --apply
"""

from __future__ import annotations

import argparse
import asyncio
import json
import sys
from dataclasses import dataclass, field
from decimal import Decimal
from pathlib import Path
from typing import Any

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from app.db.session import get_sessionmaker  # noqa: E402
from app.features.accommodations.models import Accommodation  # noqa: F401, E402
from app.features.destinations.models import Destination  # noqa: E402
from app.features.destinations.repository import DestinationRepository  # noqa: E402
from app.features.destinations.schemas import (  # noqa: E402
    DestinationActivitiesUpdate,
    DestinationHoursUpdate,
    DestinationPricesUpdate,
    DestinationUpdate,
)
from app.features.transportations.models import Transportation  # noqa: F401, E402

FACTS_DATA_PATH = (
    Path(__file__).resolve().parent / "data" / "davao_verified_facts.json"
)


@dataclass
class EnrichmentReport:
    destinations_checked: int = 0
    scalar_updated: int = 0
    fields_written: dict[str, int] = field(default_factory=dict)
    hours_written: int = 0
    prices_written: int = 0
    activities_written: int = 0
    skipped_missing_or_mismatch: list[str] = field(default_factory=list)
    changes_preview: list[str] = field(default_factory=list)


def load_facts(path: Path = FACTS_DATA_PATH) -> dict[str, Any]:
    raw = json.loads(path.read_text(encoding="utf-8"))
    return raw.get("destinations") or {}


def _is_empty_scalar(value: Any) -> bool:
    if value is None:
        return True
    if isinstance(value, str):
        return value.strip() == ""
    return False


def _values_equal(current: Any, proposed: Any) -> bool:
    if isinstance(current, Decimal) or isinstance(proposed, Decimal):
        try:
            return Decimal(str(current)) == Decimal(str(proposed))
        except Exception:
            return False
    if isinstance(current, bool) or isinstance(proposed, bool):
        return current is proposed
    return str(current or "").strip() == str(proposed or "").strip()


async def run_enrichment(
    session: AsyncSession,
    *,
    facts: dict[str, Any] | None = None,
    apply: bool = False,
) -> EnrichmentReport:
    curated = facts if facts is not None else load_facts()
    report = EnrichmentReport()
    repo = DestinationRepository(session)

    rows = (
        await session.execute(
            select(Destination)
            .where(Destination.is_active == True)  # noqa: E712
            .order_by(Destination.destination_id)
        )
    ).scalars().all()

    for dest in rows:
        report.destinations_checked += 1
        entry = curated.get(str(dest.destination_id))
        if not entry:
            continue

        expected_name = (entry.get("expected_name") or "").strip()
        if expected_name and dest.name.strip() != expected_name:
            report.skipped_missing_or_mismatch.append(
                f"[{dest.destination_id}] expected '{expected_name}' != '{dest.name}'"
            )
            continue

        force_fields = set(entry.get("force_fields") or [])
        raw_patch = entry.get("patch_fields") or {}
        pending_scalar: dict[str, Any] = {}

        for field_name, proposed_value in raw_patch.items():
            if proposed_value is None or not hasattr(dest, field_name):
                continue
            current_value = getattr(dest, field_name)
            if field_name in force_fields:
                if not _values_equal(current_value, proposed_value):
                    pending_scalar[field_name] = proposed_value
            elif _is_empty_scalar(current_value):
                pending_scalar[field_name] = proposed_value

        hours_dto: DestinationHoursUpdate | None = None
        if entry.get("hours_payload"):
            weekly, exceptions = await repo.get_hours(dest.destination_id)
            has_existing_hours = bool(weekly or exceptions) or (
                dest.open_24_hours is True and dest.hours_verified_at is not None
            )
            if not has_existing_hours:
                hours_dto = DestinationHoursUpdate.model_validate(entry["hours_payload"])

        prices_dto: DestinationPricesUpdate | None = None
        if entry.get("prices_payload"):
            existing_prices = await repo.get_prices(dest.destination_id)
            if not existing_prices:
                prices_dto = DestinationPricesUpdate.model_validate(entry["prices_payload"])

        activities_dto: DestinationActivitiesUpdate | None = None
        if entry.get("activities_payload"):
            existing_acts = await repo.get_activities(dest.destination_id)
            if not existing_acts:
                activities_dto = DestinationActivitiesUpdate.model_validate(
                    entry["activities_payload"]
                )

        if pending_scalar:
            validated = DestinationUpdate.model_validate(pending_scalar)
            for field_name in pending_scalar:
                val = getattr(validated, field_name)
                if apply:
                    setattr(dest, field_name, val)
                report.fields_written[field_name] = (
                    report.fields_written.get(field_name, 0) + 1
                )
            report.scalar_updated += 1

        if hours_dto is not None:
            if apply:
                await repo.replace_hours(dest, hours_dto)
            report.hours_written += 1

        if prices_dto is not None:
            if apply:
                await repo.replace_prices(dest, prices_dto)
            report.prices_written += 1

        if activities_dto is not None:
            if apply:
                await repo.replace_activities(dest, activities_dto)
            report.activities_written += 1

        if pending_scalar or hours_dto or prices_dto or activities_dto:
            parts = []
            if pending_scalar:
                parts.append(f"fields={sorted(pending_scalar.keys())}")
            if hours_dto:
                parts.append(f"hours({len(hours_dto.weekly)}w/24h={hours_dto.open_24_hours})")
            if prices_dto:
                parts.append(f"prices({len(prices_dto.prices)})")
            if activities_dto:
                parts.append(f"activities({len(activities_dto.activities)})")
            report.changes_preview.append(
                f"[{dest.destination_id}] {dest.name}: " + ", ".join(parts)
            )

    if apply:
        await session.commit()
    else:
        await session.rollback()
    return report


async def _run_cli(apply: bool, show_details: bool) -> EnrichmentReport:
    sessionmaker = get_sessionmaker()
    async with sessionmaker() as session:
        return await run_enrichment(session, apply=apply)


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Idempotent evidence-grounded catalog enrichment."
    )
    parser.add_argument(
        "--apply",
        action="store_true",
        help="Commit verified updates to Postgres (default is --dry-run).",
    )
    parser.add_argument(
        "--details",
        action="store_true",
        help="Print per-destination diff summary.",
    )
    args = parser.parse_args()
    report = asyncio.run(_run_cli(apply=args.apply, show_details=args.details))
    mode = "APPLIED" if args.apply else "DRY-RUN"
    print(f"[{mode}] Active checked: {report.destinations_checked}")
    print(f"  Scalar destinations updated: {report.scalar_updated}")
    print(f"  Structured hours filled:     {report.hours_written}")
    print(f"  Structured prices filled:    {report.prices_written}")
    print(f"  Structured activities filled:{report.activities_written}")
    print(f"  Field update histogram:      {dict(sorted(report.fields_written.items()))}")
    if report.skipped_missing_or_mismatch:
        print(f"  Skipped mismatches ({len(report.skipped_missing_or_mismatch)}):")
        for msg in report.skipped_missing_or_mismatch:
            print(f"    {msg}")
    if args.details and report.changes_preview:
        print("Details:")
        for line in report.changes_preview:
            print(f"  - {line}")


if __name__ == "__main__":
    main()
