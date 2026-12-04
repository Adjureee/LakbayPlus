r"""Run monthly $0 catalog pricing & hours sync using CatalogSyncService.

Respects `catalog_sync_policy.sync_interval_days` (default 30 days) so automated cron runs
do not abuse SerpApi quota unless `--force` is passed.

Examples (run from ``services/api/``):
    .\.venv\Scripts\python.exe -m scripts.sync_catalog_prices
    .\.venv\Scripts\python.exe -m scripts.sync_catalog_prices --apply
    .\.venv\Scripts\python.exe -m scripts.sync_catalog_prices --apply --force
"""

from __future__ import annotations

import argparse
import asyncio
import json
import sys
from pathlib import Path
from typing import Literal

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from app.db.session import get_sessionmaker  # noqa: E402
from app.features.catalog_sync.service import CatalogSyncService  # noqa: E402


async def execute_cli(
    *,
    apply: bool,
    force: bool,
    source: Literal["all", "serpapi", "osm"],
    max_calls: int | None,
) -> dict:
    sessionmaker = get_sessionmaker()
    async with sessionmaker() as session:
        result = await CatalogSyncService(session).run_sync(
            dry_run=not apply,
            force=force,
            source=source,
            max_calls=max_calls,
        )
        return result.model_dump(mode="json")


def main() -> None:
    parser = argparse.ArgumentParser(description="Monthly $0 catalog pricing and hours sync.")
    parser.add_argument("--apply", action="store_true", help="Persist updates to DB.")
    parser.add_argument("--force", action="store_true", help="Bypass interval cooldown.")
    parser.add_argument("--source", choices=["all", "serpapi", "osm"], default="all")
    parser.add_argument("--max-calls", type=int, default=None)
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()

    payload = asyncio.run(
        execute_cli(
            apply=args.apply,
            force=args.force,
            source=args.source,
            max_calls=args.max_calls,
        )
    )
    if args.json:
        print(json.dumps(payload, indent=2))
    else:
        print(f"Status: {payload['status']}")
        print(f"Message: {payload['message']}")
        if payload.get("next_due_at"):
            print(f"Next due: {payload['next_due_at']}")
        if payload.get("flagged_anomalies"):
            print(f"Flagged anomalies ({len(payload['flagged_anomalies'])}):")
            for item in payload["flagged_anomalies"]:
                print(f"  - [{item['destination_id']}] {item['name']}: {item['old_price']} -> {item['new_price']} ({item['delta_pct']}%)")


if __name__ == "__main__":
    main()
