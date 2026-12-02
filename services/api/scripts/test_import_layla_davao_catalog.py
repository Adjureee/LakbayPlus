"""Offline tests for import_layla_davao_catalog.py."""
from __future__ import annotations

import json
from typing import Any

import httpx
import pytest

from scripts import import_layla_davao_catalog as mod


def test_all_layla_catalog_items_validate_against_pydantic_schemas() -> None:
    items = mod.load_layla_catalog()
    assert len(items) == 47
    bundles = mod.validate_catalog_items(items)
    assert len(bundles) == 47
    for b in bundles:
        dest = b["destination"]
        assert dest["route_ready"] is False
        assert "arrival_lat" not in dest
        assert "arrival_lng" not in dest


def test_offline_dry_run_succeeds_without_network() -> None:
    res = mod.run_import(offline=True)
    assert res["exit_code"] == 0
    assert res["mode"] == "dry-run-offline"
    assert res["counts"]["items_checked"] == 47
    assert res["counts"]["destinations_to_create"] == 47
    assert res["counts"]["accommodations_planned_or_applied"] >= 20


def test_apply_flow_creates_and_is_idempotent(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("LAKBAY_ADMIN_EMAIL", "admin@lakbay.test")
    monkeypatch.setenv("LAKBAY_ADMIN_PASSWORD", "secret-never-logged")

    destinations_db: dict[int, dict[str, Any]] = {}
    hours_db: dict[int, dict[str, Any]] = {}
    prices_db: dict[int, dict[str, Any]] = {}
    acc_db: dict[int, list[dict[str, Any]]] = {}
    next_id = 100
    calls: list[tuple[str, str]] = []

    def handler(request: httpx.Request) -> httpx.Response:
        nonlocal next_id
        path = request.url.path
        calls.append((request.method, path))
        if path.endswith("/auth/login"):
            return httpx.Response(200, json={"tokens": {"access_token": "tok-abc"}})
        if path.endswith("/destinations") and request.method == "GET":
            return httpx.Response(200, json=list(destinations_db.values()))
        if path.endswith("/destinations") and request.method == "POST":
            body = json.loads(request.content.decode("utf-8"))
            did = next_id
            next_id += 1
            destinations_db[did] = {"destination_id": did, **body}
            return httpx.Response(201, json=destinations_db[did])
        parts = path.removeprefix("/api/v1/destinations/").split("/")
        did = int(parts[0])
        if parts[1] == "hours":
            if request.method == "GET":
                return httpx.Response(200, json=hours_db.get(did, {}))
            hours_db[did] = json.loads(request.content.decode("utf-8"))
            return httpx.Response(200, json=hours_db[did])
        if parts[1] == "prices":
            if request.method == "GET":
                return httpx.Response(200, json=prices_db.get(did, {}))
            prices_db[did] = json.loads(request.content.decode("utf-8"))
            return httpx.Response(200, json=prices_db[did])
        if parts[1] == "accommodations":
            if request.method == "GET":
                return httpx.Response(200, json=acc_db.get(did, []))
            body = json.loads(request.content.decode("utf-8"))
            created = {"accommodation_id": len(acc_db.get(did, [])) + 1, "destination_id": did, **body}
            acc_db.setdefault(did, []).append(created)
            return httpx.Response(201, json=created)
        return httpx.Response(404)

    client = httpx.Client(
        base_url="https://mock.lakbay.local/api/v1",
        transport=httpx.MockTransport(handler),
    )

    res1 = mod.run_import(apply=True, api_client=client)
    assert res1["counts"]["destinations_to_create"] == 47
    assert len(destinations_db) == 47

    calls.clear()
    res2 = mod.run_import(apply=True, api_client=client)
    write_calls = [c for c in calls if c[0] in {"POST", "PUT"} and not c[1].endswith("/auth/login")]
    assert write_calls == []
    assert res2["counts"]["destinations_to_create"] == 0
    assert res2["counts"]["destinations_existing"] == 47
    assert res2["counts"]["accommodations_planned_or_applied"] == 0
