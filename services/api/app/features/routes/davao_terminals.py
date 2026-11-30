"""Verified Davao Region overland bus terminals and ferry-bus transfer hubs.

Coordinates are verified against OpenStreetMap / Mapcarta public listings.
Used to provide honest public-transport hub guidance and highway bus corridors
without fabricating unmapped local street bus lines.
"""

from __future__ import annotations

from dataclasses import dataclass
from math import asin, cos, radians, sin, sqrt


@dataclass(frozen=True)
class DavaoTransitTerminal:
    id: str
    name: str
    short_name: str
    city: str
    province: str
    hub_type: str  # "bus_terminal" | "ferry_bus_hub"
    island_group: str  # "mainland" | "samal"
    lat: float
    lng: float
    source: str


DAVAO_TRANSIT_TERMINALS: tuple[DavaoTransitTerminal, ...] = (
    DavaoTransitTerminal(
        id="davao_ecoland",
        name="Davao City Overland Transport Terminal (Ecoland)",
        short_name="Ecoland Bus Terminal",
        city="Davao City",
        province="Davao del Sur",
        hub_type="bus_terminal",
        island_group="mainland",
        lat=7.05534,
        lng=125.60116,
        source="OpenStreetMap / Mapcarta",
    ),
    DavaoTransitTerminal(
        id="tagum_totit",
        name="Tagum City Overland Transport Integrated Terminal (TOTIT)",
        short_name="Tagum Bus Terminal",
        city="Tagum City",
        province="Davao del Norte",
        hub_type="bus_terminal",
        island_group="mainland",
        lat=7.46126,
        lng=125.79891,
        source="OpenStreetMap / Mapcarta",
    ),
    DavaoTransitTerminal(
        id="panabo_terminal",
        name="Panabo City Integrated Bus & Jeepney Terminal",
        short_name="Panabo Bus Terminal",
        city="Panabo City",
        province="Davao del Norte",
        hub_type="bus_terminal",
        island_group="mainland",
        lat=7.29842,
        lng=125.68021,
        source="OpenStreetMap / Mapcarta",
    ),
    DavaoTransitTerminal(
        id="digos_dcott",
        name="Digos City Overland Transport Terminal (DCOTT)",
        short_name="Digos Bus Terminal",
        city="Digos City",
        province="Davao del Sur",
        hub_type="bus_terminal",
        island_group="mainland",
        lat=6.73868,
        lng=125.36625,
        source="OpenStreetMap / Mapcarta",
    ),
    DavaoTransitTerminal(
        id="mati_terminal",
        name="Mati City Bus Terminal (Centennial Transport Complex)",
        short_name="Mati Bus Terminal",
        city="Mati City",
        province="Davao Oriental",
        hub_type="bus_terminal",
        island_group="mainland",
        lat=6.95744,
        lng=126.20773,
        source="OpenStreetMap / Mapcarta",
    ),
    DavaoTransitTerminal(
        id="sasa_wharf",
        name="Sasa Wharf Ferry-Bus Hub",
        short_name="Sasa Wharf",
        city="Davao City",
        province="Davao del Sur",
        hub_type="ferry_bus_hub",
        island_group="mainland",
        lat=7.13051,
        lng=125.66151,
        source="OpenStreetMap / Maptons",
    ),
    DavaoTransitTerminal(
        id="sta_ana_wharf",
        name="Sta. Ana Wharf Ferry-Bus Hub",
        short_name="Sta. Ana Wharf",
        city="Davao City",
        province="Davao del Sur",
        hub_type="ferry_bus_hub",
        island_group="mainland",
        lat=7.07755,
        lng=125.62776,
        source="OpenStreetMap / Mapcarta",
    ),
)


def _haversine_km(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    r = 6371.0
    dlat = radians(lat2 - lat1)
    dlng = radians(lng2 - lng1)
    a = (
        sin(dlat / 2) ** 2
        + cos(radians(lat1)) * cos(radians(lat2)) * sin(dlng / 2) ** 2
    )
    return 2 * r * asin(sqrt(min(1.0, max(0.0, a))))


def nearest_terminal(
    lat: float,
    lng: float,
    *,
    hub_type: str | None = None,
    max_km: float = 45.0,
) -> DavaoTransitTerminal | None:
    best: DavaoTransitTerminal | None = None
    best_dist = max_km
    for t in DAVAO_TRANSIT_TERMINALS:
        if hub_type is not None and t.hub_type != hub_type:
            continue
        dist = _haversine_km(lat, lng, t.lat, t.lng)
        if dist <= best_dist:
            best = t
            best_dist = dist
    return best


def serialize_terminals() -> list[dict[str, object]]:
    return [
        {
            "id": t.id,
            "name": t.name,
            "short_name": t.short_name,
            "city": t.city,
            "province": t.province,
            "hub_type": t.hub_type,
            "island_group": t.island_group,
            "lat": t.lat,
            "lng": t.lng,
            "source": t.source,
        }
        for t in DAVAO_TRANSIT_TERMINALS
    ]
