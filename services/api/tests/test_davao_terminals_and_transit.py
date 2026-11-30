from fastapi.testclient import TestClient

from app.features.routes.davao_terminals import (
    DAVAO_TRANSIT_TERMINALS,
    nearest_terminal,
)


def test_davao_terminals_endpoint_returns_verified_hubs(client: TestClient) -> None:
    resp = client.get("/api/v1/routes/terminals")
    assert resp.status_code == 200
    body = resp.json()
    assert body["total"] == len(DAVAO_TRANSIT_TERMINALS)
    ids = {item["id"] for item in body["items"]}
    assert "davao_ecoland" in ids
    assert "tagum_totit" in ids
    assert "digos_dcott" in ids
    assert "mati_terminal" in ids
    assert "panabo_terminal" in ids


def test_nearest_terminal_matches_ecoland_and_tagum() -> None:
    near_davao = nearest_terminal(7.065, 125.608, hub_type="bus_terminal")
    assert near_davao is not None
    assert near_davao.id == "davao_ecoland"

    near_tagum = nearest_terminal(7.447, 125.809, hub_type="bus_terminal")
    assert near_tagum is not None
    assert near_tagum.id == "tagum_totit"
