"""Idempotent Admin API importer for Layla-discovered, OSM-verified Davao Region places & hotels.

Default mode is ``--dry-run``: validates every destination, hours, price, and
accommodation payload against real Pydantic schemas and checks existing live
catalog names before planning any writes.

Use ``--apply`` with ``LAKBAY_ADMIN_EMAIL`` and ``LAKBAY_ADMIN_PASSWORD`` set
in the environment to execute authenticated Admin API writes.

Examples (run from ``services/api/``):
    ./.venv/Scripts/python.exe -m scripts.import_layla_davao_catalog --dry-run
    ./.venv/Scripts/python.exe -m scripts.import_layla_davao_catalog --dry-run --offline
    ./.venv/Scripts/python.exe -m scripts.import_layla_davao_catalog --apply
"""

from __future__ import annotations

import argparse
import json
import os
import sys
from datetime import datetime, timezone
from decimal import Decimal
from pathlib import Path
from typing import Any

import httpx

from app.features.accommodations.schemas import AccommodationCreate
from app.features.destinations.schemas import (
    DestinationCreate,
    DestinationHoursUpdate,
    DestinationPricesUpdate,
)

DEFAULT_API_BASE_URL = "https://lakbay-api-rioi.onrender.com/api/v1"
DEFAULT_CATALOG_PATH = Path(__file__).resolve().parent / "data" / "layla_davao_catalog.json"
VERIFIED_AT = datetime(2026, 12, 2, 8, 34, 0, tzinfo=timezone.utc)
ARRIVAL_GUARD_FIELDS = frozenset({
    "arrival_lat",
    "arrival_lng",
    "arrival_source_url",
    "arrival_verified_at",
    "route_ready",
})


def load_layla_catalog(path: Path = DEFAULT_CATALOG_PATH) -> list[dict[str, Any]]:
    raw = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(raw, list):
        raise ValueError("Layla catalog JSON must be a list.")
    return raw


def _daily_weekly(opens_at: str, closes_at: str) -> list[dict[str, Any]]:
    return [
        {"weekday": d, "is_closed": False, "opens_at": opens_at, "closes_at": closes_at}
        for d in range(7)
    ]


def build_destination_payload(item: dict[str, Any]) -> dict[str, Any]:
    """Build and validate a DestinationCreate payload (never mutates arrival_* or route_ready)."""
    payload: dict[str, Any] = {
        "name": item["name"],
        "description": item.get("description"),
        "district": item.get("district"),
        "location": item.get("location"),
        "category": item.get("category"),
        "lat": float(item["lat"]),
        "lng": float(item["lng"]),
        "route_ready": False,
        "operating_status": "open",
        "budget_class": item.get("budget_class"),
        "island_group": item.get("island_group"),
        "operating_hours": item.get("operating_hours"),
        "entrance_fee": item.get("entrance_fee"),
    }
    if item.get("estimated_cost") is not None:
        payload["estimated_cost"] = Decimal(str(item["estimated_cost"]))
    elif item.get("night_rate_php") is not None:
        payload["estimated_cost"] = Decimal(str(round(float(item["night_rate_php"]), 2)))
        payload["overnight_fee"] = f"From PHP {float(item['night_rate_php']):,.2f} / night"

    model = DestinationCreate.model_validate(payload)
    dumped = model.model_dump(mode="json", exclude_none=True)
    for guarded in ARRIVAL_GUARD_FIELDS - {"route_ready"}:
        dumped.pop(guarded, None)
    return dumped


def build_hours_payload(item: dict[str, Any]) -> dict[str, Any] | None:
    if not item.get("open_24_hours") and not item.get("weekly"):
        return None
    source_url = item.get("source_url") or "https://www.openstreetmap.org/"
    if item.get("open_24_hours"):
        raw = {
            "open_24_hours": True,
            "hours_source_url": source_url,
            "hours_verified_at": VERIFIED_AT,
            "weekly": [],
            "exceptions": [],
        }
    else:
        opens_at, closes_at = item["weekly"]
        raw = {
            "open_24_hours": False,
            "hours_source_url": source_url,
            "hours_verified_at": VERIFIED_AT,
            "weekly": _daily_weekly(opens_at, closes_at),
            "exceptions": [],
        }
    return DestinationHoursUpdate.model_validate(raw).model_dump(mode="json")


def build_prices_payload(item: dict[str, Any]) -> dict[str, Any] | None:
    if item.get("estimated_cost") is None or item.get("category") in {"hotel", "resort", "beach resort"}:
        return None
    if item.get("category") in {"restaurant", "cafe"}:
        return None
    source_url = item.get("source_url") or "https://www.openstreetmap.org/"
    raw = {
        "fees_source_url": source_url,
        "fees_verified_at": VERIFIED_AT,
        "prices": [
            {
                "item": "entrance",
                "audience": "adult",
                "amount": Decimal(str(round(float(item["estimated_cost"]), 2))),
                "unit": "per_person",
                "note": item.get("entrance_fee") or "Estimated entrance fee.",
            }
        ],
    }
    return DestinationPricesUpdate.model_validate(raw).model_dump(mode="json")


def build_accommodation_payload(item: dict[str, Any]) -> dict[str, Any] | None:
    if item.get("night_rate_php") is None or not item.get("room_type"):
        return None
    raw = {
        "name": item["name"],
        "room_type": item["room_type"],
        "price": Decimal(str(round(float(item["night_rate_php"]), 2))),
        "currency": "PHP",
        "charging_unit": "per_room_per_night",
        "capacity": 2,
        "description": item.get("description"),
        "is_available": True,
    }
    return AccommodationCreate.model_validate(raw).model_dump(mode="json")


def validate_catalog_items(items: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """Validate every item against Pydantic schemas and return normalized bundles."""
    bundles = []
    for item in items:
        bundles.append({
            "name": item["name"],
            "destination": build_destination_payload(item),
            "hours": build_hours_payload(item),
            "prices": build_prices_payload(item),
            "accommodation": build_accommodation_payload(item),
        })
    return bundles


def fetch_existing_by_name(client: httpx.Client) -> dict[str, dict[str, Any]]:
    by_name: dict[str, dict[str, Any]] = {}
    offset = 0
    while True:
        resp = client.get("/destinations", params={"limit": 100, "offset": offset})
        resp.raise_for_status()
        page = resp.json()
        for row in page:
            by_name[str(row["name"]).strip().lower()] = row
        if len(page) < 100:
            break
        offset += len(page)
    return by_name


def login_admin(client: httpx.Client, *, email: str, password: str) -> str:
    resp = client.post("/auth/login", json={"email": email, "password": password})
    resp.raise_for_status()
    payload = resp.json()
    token = (payload.get("tokens") or {}).get("access_token") or payload.get("access_token")
    if not token:
        raise RuntimeError("Login response did not contain tokens.access_token.")
    return str(token)


def run_import(
    *,
    apply: bool = False,
    offline: bool = False,
    base_url: str | None = None,
    catalog_path: Path = DEFAULT_CATALOG_PATH,
    api_client: httpx.Client | None = None,
) -> dict[str, Any]:
    if apply and offline:
        raise ValueError("--apply cannot be combined with --offline.")

    missing_creds = [
        k for k in ("LAKBAY_ADMIN_EMAIL", "LAKBAY_ADMIN_PASSWORD")
        if not os.environ.get(k)
    ]
    if apply and missing_creds:
        return {
            "mode": "error",
            "exit_code": 2,
            "missing_env_vars": missing_creds,
        }

    items = load_layla_catalog(catalog_path)
    bundles = validate_catalog_items(items)
    resolved_base_url = (
        base_url or os.environ.get("LAKBAY_API_BASE_URL") or DEFAULT_API_BASE_URL
    ).rstrip("/")

    own_client = api_client is None and not offline
    client = (
        api_client
        if api_client is not None
        else (httpx.Client(base_url=resolved_base_url, timeout=30.0) if not offline else None)
    )

    try:
        existing_by_name: dict[str, dict[str, Any]] = {}
        auth_headers: dict[str, str] = {}
        if not offline:
            assert client is not None
            existing_by_name = fetch_existing_by_name(client)
            if apply:
                token = login_admin(
                    client,
                    email=os.environ["LAKBAY_ADMIN_EMAIL"],
                    password=os.environ["LAKBAY_ADMIN_PASSWORD"],
                )
                auth_headers = {"Authorization": f"Bearer {token}"}

        counts = {
            "items_checked": len(bundles),
            "destinations_to_create": 0,
            "destinations_existing": 0,
            "hours_planned_or_applied": 0,
            "prices_planned_or_applied": 0,
            "accommodations_planned_or_applied": 0,
        }
        actions: list[dict[str, Any]] = []

        for bundle in bundles:
            name_key = bundle["name"].strip().lower()
            existing = existing_by_name.get(name_key)
            ops: list[str] = []
            dest_id = int(existing["destination_id"]) if existing else None

            if existing is None:
                counts["destinations_to_create"] += 1
                ops.append("POST /destinations")
                if apply:
                    assert client is not None
                    r = client.post("/destinations", json=bundle["destination"], headers=auth_headers)
                    r.raise_for_status()
                    dest_id = int(r.json()["destination_id"])
            else:
                counts["destinations_existing"] += 1

            # Subresources (hours, prices, accommodations)
            if bundle["hours"] is not None:
                do_hours = True
                if not offline and dest_id is not None:
                    assert client is not None
                    rh = client.get(f"/destinations/{dest_id}/hours")
                    rh.raise_for_status()
                    h_data = rh.json()
                    do_hours = not (bool(h_data.get("weekly")) or bool(h_data.get("open_24_hours")))
                if do_hours:
                    counts["hours_planned_or_applied"] += 1
                    ops.append("PUT /hours")
                    if apply and dest_id is not None:
                        assert client is not None
                        client.put(
                            f"/destinations/{dest_id}/hours",
                            json=bundle["hours"],
                            headers=auth_headers,
                        ).raise_for_status()

            if bundle["prices"] is not None:
                do_prices = True
                if not offline and dest_id is not None:
                    assert client is not None
                    rp = client.get(f"/destinations/{dest_id}/prices")
                    rp.raise_for_status()
                    do_prices = not bool(rp.json().get("prices"))
                if do_prices:
                    counts["prices_planned_or_applied"] += 1
                    ops.append("PUT /prices")
                    if apply and dest_id is not None:
                        assert client is not None
                        client.put(
                            f"/destinations/{dest_id}/prices",
                            json=bundle["prices"],
                            headers=auth_headers,
                        ).raise_for_status()

            if bundle["accommodation"] is not None:
                do_acc = True
                if not offline and dest_id is not None:
                    assert client is not None
                    ra = client.get(f"/destinations/{dest_id}/accommodations")
                    ra.raise_for_status()
                    acc_keys = {
                        (str(x.get("name", "")).strip().lower(), str(x.get("room_type", "")).strip().lower())
                        for x in ra.json()
                    }
                    target_key = (
                        bundle["accommodation"]["name"].strip().lower(),
                        bundle["accommodation"]["room_type"].strip().lower(),
                    )
                    do_acc = target_key not in acc_keys
                if do_acc:
                    counts["accommodations_planned_or_applied"] += 1
                    ops.append("POST /accommodations")
                    if apply and dest_id is not None:
                        assert client is not None
                        client.post(
                            f"/destinations/{dest_id}/accommodations",
                            json=bundle["accommodation"],
                            headers=auth_headers,
                        ).raise_for_status()

            actions.append({"name": bundle["name"], "destination_id": dest_id, "ops": ops})

        return {
            "mode": "live-applied" if apply else ("dry-run-offline" if offline else "dry-run-live-read"),
            "api_base_url": resolved_base_url,
            "counts": counts,
            "actions": actions,
            "exit_code": 0,
        }
    finally:
        if own_client and client is not None:
            client.close()


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--dry-run", action="store_true")
    mode.add_argument("--apply", action="store_true")
    parser.add_argument("--offline", action="store_true")
    parser.add_argument("--base-url", default=None)
    args = parser.parse_args(argv)

    summary = run_import(apply=args.apply, offline=args.offline, base_url=args.base_url)
    if summary["exit_code"] != 0:
        print(f"Missing env vars: {', '.join(summary['missing_env_vars'])}", file=sys.stderr)
        return int(summary["exit_code"])

    print(f"Mode: {summary['mode']}")
    print(f"Summary counts: {summary['counts']}")
    for act in summary["actions"]:
        print(f"  {act['name']:40s} -> {', '.join(act['ops']) or 'no-op'}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
