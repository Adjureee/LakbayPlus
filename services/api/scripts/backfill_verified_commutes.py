"""Idempotent, schema-validated backfill for structured `commute_routes` & `commute_steps`.

Reads ``scripts/data/davao_verified_commutes.json`` (derived strictly from
verified Neon ``transportations``, ``sea_links``/``sea_ports``, regional Davao
corridor rates, and cited source URLs). Keeps existing active commute routes
untouched (non-clobbering). Unknown leg minutes or fares stay NULL.

Default mode is ``--dry-run`` (zero DB writes). Pass ``--apply`` to commit.
"""

from __future__ import annotations

import argparse
import asyncio
import json
import sys
from dataclasses import dataclass, field
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from app.db.base import import_model_modules  # noqa: E402
from app.db.session import get_sessionmaker  # noqa: E402
from app.features.commute.models import CommuteRoute, CommuteStep  # noqa: E402
from app.features.commute.schemas import CommuteRouteInput  # noqa: E402
from app.features.destinations.models import Destination  # noqa: E402

import_model_modules()

COMMUTES_DATA_PATH = (
    Path(__file__).resolve().parent / "data" / "davao_verified_commutes.json"
)


@dataclass
class CommuteBackfillReport:
    destinations_checked: int = 0
    routes_created: int = 0
    steps_created: int = 0
    skipped_existing: int = 0
    skipped_mismatch: list[str] = field(default_factory=list)


def load_commute_facts(path: Path = COMMUTES_DATA_PATH) -> dict[str, Any]:
    raw = json.loads(path.read_text(encoding="utf-8"))
    return raw.get("destinations") or {}


async def run_commute_backfill(
    session: AsyncSession,
    *,
    facts: dict[str, Any] | None = None,
    apply: bool = False,
) -> CommuteBackfillReport:
    curated = facts if facts is not None else load_commute_facts()
    report = CommuteBackfillReport()

    dests = (
        await session.execute(
            select(Destination)
            .where(Destination.is_active == True)  # noqa: E712
            .order_by(Destination.destination_id)
        )
    ).scalars().all()

    existing_dest_ids = set(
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

    now = datetime.now(timezone.utc)
    for dest in dests:
        report.destinations_checked += 1
        entry = curated.get(str(dest.destination_id))
        if not entry:
            continue
        if dest.destination_id in existing_dest_ids:
            report.skipped_existing += 1
            continue

        expected_name = (entry.get("expected_name") or "").strip()
        if expected_name and dest.name.strip() != expected_name:
            report.skipped_mismatch.append(
                f"[{dest.destination_id}] expected '{expected_name}' != '{dest.name}'"
            )
            continue

        for raw_route in entry.get("routes") or []:
            dto = CommuteRouteInput.model_validate(raw_route)
            if apply:
                route_row = CommuteRoute(
                    destination_id=dest.destination_id,
                    start_area=dto.start_area,
                    notes=dto.notes,
                    source_url=dto.source_url,
                    is_verified=dto.is_verified,
                    verified_at=now if dto.is_verified else None,
                    is_active=dto.is_active,
                )
                session.add(route_row)
                await session.flush()
                for idx, step_dto in enumerate(dto.steps, start=1):
                    session.add(
                        CommuteStep(
                            commute_route_id=route_row.commute_route_id,
                            step_order=idx,
                            vehicle=step_dto.vehicle,
                            from_place=step_dto.from_place,
                            to_place=step_dto.to_place,
                            get_off_at=step_dto.get_off_at,
                            minutes=step_dto.minutes,
                            fare_php=step_dto.fare_php,
                            charging_unit=step_dto.charging_unit,
                            notes=step_dto.notes,
                        )
                    )
            report.routes_created += 1
            report.steps_created += len(dto.steps)

    if apply:
        await session.commit()
    else:
        await session.rollback()
    return report


async def _run_cli(apply: bool) -> CommuteBackfillReport:
    sessionmaker = get_sessionmaker()
    async with sessionmaker() as session:
        return await run_commute_backfill(session, apply=apply)


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Backfill verified multi-step commute routes and steps."
    )
    parser.add_argument(
        "--apply",
        action="store_true",
        help="Commit verified commute routes to Postgres (default is --dry-run).",
    )
    args = parser.parse_args()
    report = asyncio.run(_run_cli(apply=args.apply))
    mode = "APPLIED" if args.apply else "DRY-RUN"
    print(f"[{mode}] Destinations checked: {report.destinations_checked}")
    print(f"  Routes created:  {report.routes_created}")
    print(f"  Steps created:   {report.steps_created}")
    print(f"  Skipped existing:{report.skipped_existing}")
    if report.skipped_mismatch:
        print(f"  Skipped mismatches: {report.skipped_mismatch}")


if __name__ == "__main__":
    main()
