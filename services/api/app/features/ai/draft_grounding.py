"""Catalog grounding and geographic sanity helpers for trip drafts and options."""

import re
from decimal import Decimal
from typing import Any

from app.features.ai.claims import CLAIM_NOTE, check_claims
from app.features.ai.destination_resolver import (
    match_destinations,
    pick_single_destination,
)
from app.features.ai.grounding import FIGURE_NOTE, NO_DATA_ANSWER, ground_figures
from app.features.ai.schemas import AIItineraryOption
from app.features.destinations.models import Destination
from app.features.planning.schemas import PlanningPreviewResponse
from app.features.routes.day_planner import (
    StopPlanInput,
    normalize_island_group,
    plan_multi_day_route,
)
from app.features.routes.sea_planner import PlannerPoint, haversine_km
from app.features.transportations.models import Transportation

_FILLER_ACTIVITY_CATEGORIES = frozenset({
    "food", "meal", "restaurant", "dining", "cafe",
    "transit", "travel", "ferry", "boat",
    "stay", "hotel", "accommodation", "rest", "buffer", "depart", "return",
})
_FILLER_ACTIVITY_WORDS = re.compile(
    r"\b(?:breakfast|lunch|dinner|merienda|snack|coffee|ferry|barge|roro|pier|"
    r"wharf|port|check[- ]?in|check[- ]?out|drive|transfer|travel|return|depart|"
    r"arrival|arrive|rest)\b",
    re.IGNORECASE,
)


def _match_draft_destination(
    title: str,
    dest_id: Any,
    *,
    by_id: dict[int, Destination],
    by_lower: dict[str, Destination],
    catalog_pairs: list[tuple[int, str]],
) -> Destination | None:
    if isinstance(dest_id, int) and not isinstance(dest_id, bool) and dest_id in by_id:
        return by_id[dest_id]
    normalized = " ".join(title.split()).casefold()
    if normalized in by_lower:
        return by_lower[normalized]
    picked = pick_single_destination(title, catalog_pairs)
    if picked is not None and picked.destination_id in by_id:
        return by_id[picked.destination_id]
    matches = match_destinations(title, catalog_pairs)
    if matches and (matches[0].full or matches[0].strong):
        return by_id.get(matches[0].destination_id)
    return None


def _is_logistics_or_meal_activity(activity: dict) -> bool:
    category = str(activity.get("category") or "").strip().lower()
    title = str(activity.get("title") or "").strip()
    return category in _FILLER_ACTIVITY_CATEGORIES or bool(
        _FILLER_ACTIVITY_WORDS.search(title)
    )


def _has_geo_violation(
    days_with_stops: list[list[Destination]],
    *,
    max_same_day_jump_km: float = 140.0,
) -> bool:
    seen_islands: set[str] = set()
    current_island: str | None = None
    for stops in days_with_stops:
        for dest in stops:
            island = normalize_island_group(getattr(dest, "island_group", None))
            if island != current_island:
                if island in seen_islands:
                    return True
                seen_islands.add(island)
                current_island = island
        if len(days_with_stops) >= 2:
            for a, b in zip(stops, stops[1:]):
                if (
                    haversine_km(
                        PlannerPoint(float(a.lat), float(a.lng), None),
                        PlannerPoint(float(b.lat), float(b.lng), None),
                    )
                    > max_same_day_jump_km
                ):
                    return True
    return False


def _support_peso_text(value: Any) -> str | None:
    if value is None or isinstance(value, bool):
        return None
    if isinstance(value, (int, float, Decimal)):
        return f"₱{value}"
    text = str(value).strip()
    if not text:
        return None
    return f"₱{text}" if re.fullmatch(r"\d[\d,]*(?:\.\d+)?", text) else text


def _strip_grounding_notes(text: str) -> str:
    return (
        text.replace(NO_DATA_ANSWER, "")
        .replace(FIGURE_NOTE, "")
        .replace(CLAIM_NOTE, "")
        .strip()
    )


def _destination_support_text(
    dest: Any,
    *,
    accommodations: list[Any] | None = None,
    transportations: list[Any] | None = None,
) -> str:
    """Build full grounding support text for one catalog destination and linked options."""
    dest_id = getattr(dest, "destination_id", None)
    cost = getattr(dest, "estimated_cost", None)
    cost_text = f"₱{cost}" if isinstance(cost, (int, float, Decimal)) and cost > 0 else None
    raw_hours = getattr(dest, "operating_hours", None)
    hours_text = raw_hours or ("Open 24 hours" if getattr(dest, "open_24_hours", False) else None)
    parts: list[str] = [
        str(v)
        for v in (
            getattr(dest, "name", None),
            getattr(dest, "category", None),
            getattr(dest, "location", None),
            getattr(dest, "district", None),
            hours_text,
            _support_peso_text(getattr(dest, "entrance_fee", None)),
            _support_peso_text(getattr(dest, "overnight_fee", None)),
            cost_text,
            getattr(dest, "how_to_get_there", None),
            getattr(dest, "estimated_travel_time", None),
            getattr(dest, "travel_notes", None),
            getattr(dest, "description", None),
        )
        if v is not None and str(v).strip()
    ]
    for acc in accommodations or ():
        if dest_id is None or getattr(acc, "destination_id", None) != dest_id:
            continue
        raw_price = getattr(acc, "price", None)
        if raw_price is None:
            raw_price = getattr(acc, "listed_price", None)
        parts.extend(
            str(v)
            for v in (
                getattr(acc, "name", None),
                getattr(acc, "room_type", None),
                _support_peso_text(raw_price),
                getattr(acc, "charging_unit", None) or getattr(acc, "price_basis", None),
            )
            if v is not None and str(v).strip()
        )
    for tr in transportations or ():
        if dest_id is None or getattr(tr, "destination_id", None) != dest_id:
            continue
        raw_price = getattr(tr, "price", None)
        if raw_price is None:
            raw_price = getattr(tr, "listed_price", None)
        dur_mins = getattr(tr, "duration_minutes", None)
        parts.extend(
            str(v)
            for v in (
                getattr(tr, "vehicle_type", None),
                getattr(tr, "transport_mode", None),
                getattr(tr, "route_from", None),
                getattr(tr, "route_to", None),
                _support_peso_text(raw_price),
                f"{dur_mins} minutes" if dur_mins is not None else None,
                getattr(tr, "duration_text", None),
            )
            if v is not None and str(v).strip()
        )
    return " ".join(parts)


def _preview_support_fragments(preview: Any) -> tuple[str, dict[int, str]]:
    """Extract verified budget and route/OSRM figures computed by PlanningService."""
    general_parts: list[str] = []
    by_place: dict[int, list[str]] = {}

    budget = getattr(preview, "budget", None)
    for val in (
        getattr(preview, "whole_trip_budget", None),
        getattr(budget, "priced_subtotal", None),
        getattr(budget, "total_estimate", None),
        getattr(budget, "remaining_budget", None),
        getattr(budget, "suggested_trip_funds", None),
        getattr(budget, "over_budget_amount", None),
        getattr(budget, "reserve_amount", None),
    ):
        peso = _support_peso_text(val)
        if peso:
            general_parts.append(peso)
    for line in getattr(budget, "lines", None) or ():
        for val in (getattr(line, "amount", None), getattr(line, "unit_amount", None)):
            peso = _support_peso_text(val)
            if peso:
                general_parts.append(peso)

    route = getattr(preview, "route", None)
    summary = getattr(route, "summary", None)
    if summary is not None:
        if summary.total_distance_km is not None:
            general_parts.append(f"{summary.total_distance_km} km")
        if summary.total_duration_minutes is not None:
            general_parts.append(f"{summary.total_duration_minutes} minutes")
        for leg in getattr(summary, "legs", None) or ():
            leg_text = f"{leg.distance_km} km {leg.duration_minutes} minutes"
            general_parts.append(leg_text)
            for did in (leg.from_destination_id, leg.to_destination_id):
                if isinstance(did, int):
                    by_place.setdefault(did, []).append(leg_text)
            for crossing in getattr(leg, "sea_crossings", None) or ():
                c_parts = [
                    f"{crossing.distance_km} km",
                    f"{crossing.crossing_minutes} minutes",
                    f"{crossing.typical_wait_minutes} minutes",
                    _support_peso_text(crossing.fare_passenger),
                    _support_peso_text(crossing.fare_vehicle),
                ]
                c_text = " ".join(p for p in c_parts if p)
                general_parts.append(c_text)
                for did in (leg.from_destination_id, leg.to_destination_id):
                    if isinstance(did, int):
                        by_place.setdefault(did, []).append(c_text)
        for crossing in getattr(summary, "sea_crossings", None) or ():
            c_parts = [
                f"{crossing.distance_km} km",
                f"{crossing.crossing_minutes} minutes",
                f"{crossing.typical_wait_minutes} minutes",
                _support_peso_text(crossing.fare_passenger),
                _support_peso_text(crossing.fare_vehicle),
            ]
            c_text = " ".join(p for p in c_parts if p)
            general_parts.append(c_text)

    fuel = getattr(preview, "fuel", None)
    if fuel is not None:
        for val in (
            f"{fuel.distance_km} km" if getattr(fuel, "distance_km", None) is not None else None,
            _support_peso_text(getattr(fuel, "amount", None)),
        ):
            if val:
                general_parts.append(val)

    return (
        " ".join(general_parts),
        {did: " ".join(parts) for did, parts in by_place.items()},
    )


def _ground_trip_draft(
    draft: dict,
    destinations: list[Destination],
    *,
    network=None,
    request_text: str = "",
    accommodations: list[Any] | None = None,
    transportations: list[Any] | None = None,
) -> dict:
    """Resolve trip-draft stops to catalog rows, drop ungrounded attractions, and cluster days."""
    raw_days = draft.get("days")
    if not destinations or not isinstance(raw_days, list):
        return draft

    by_id = {dest.destination_id: dest for dest in destinations}
    by_lower = {" ".join(dest.name.split()).casefold(): dest for dest in destinations}
    catalog_pairs = [(dest.destination_id, dest.name) for dest in destinations]

    day_entries: list[tuple[dict, list[tuple[dict, Destination | None]]]] = []
    any_grounded = False
    for day in raw_days:
        if not isinstance(day, dict):
            continue
        raw_acts = day.get("activities")
        if not isinstance(raw_acts, list):
            continue
        kept: list[tuple[dict, Destination | None]] = []
        for activity in raw_acts:
            if not isinstance(activity, dict):
                continue
            title = str(activity.get("title") or "").strip()
            if not title:
                continue
            dest = _match_draft_destination(
                title,
                activity.get("destination_id"),
                by_id=by_id,
                by_lower=by_lower,
                catalog_pairs=catalog_pairs,
            )
            if dest is not None:
                any_grounded = True
                enriched = {
                    **activity,
                    "destination_id": dest.destination_id,
                    "lat": float(dest.lat),
                    "lng": float(dest.lng),
                    "island_group": getattr(dest, "island_group", None),
                    "district": dest.district,
                }
                kept.append((enriched, dest))
            elif _is_logistics_or_meal_activity(activity):
                kept.append((dict(activity), None))
        if kept:
            day_entries.append((dict(day), kept))

    if draft.get("should_create_itinerary") is True and not any_grounded:
        return {**draft, "should_create_itinerary": False, "days": []}
    if not any_grounded:
        return draft

    # Fill coordinates on meal/transit items from nearest grounded stop in that day.
    first_grounded = next(
        dest for _, acts in day_entries for _, dest in acts if dest is not None
    )
    cleaned_days: list[dict] = []
    days_dests: list[list[Destination]] = []
    for day_meta, acts in day_entries:
        day_anchor = next((d for _, d in acts if d is not None), first_grounded)
        cur_anchor = day_anchor
        day_acts: list[dict] = []
        day_dest_list: list[Destination] = []
        for act, dest in acts:
            if dest is not None:
                cur_anchor = dest
                if not day_dest_list or day_dest_list[-1].destination_id != dest.destination_id:
                    day_dest_list.append(dest)
                day_acts.append(act)
            else:
                # Always anchor meal/transit stops to the nearest verified catalog stop
                # instead of keeping potentially fabricated LLM coordinates.
                act = {
                    **act,
                    "lat": float(cur_anchor.lat),
                    "lng": float(cur_anchor.lng),
                    "island_group": getattr(cur_anchor, "island_group", None),
                    "district": getattr(cur_anchor, "district", None),
                }
                day_acts.append(act)
        cleaned_days.append({
            **day_meta,
            "day": len(cleaned_days) + 1,
            "activities": day_acts,
        })
        days_dests.append(day_dest_list)

    # Re-cluster grounded stops if days ping-pong across islands or make impossible same-day jumps.
    unique_dests: dict[int, Destination] = {}
    act_by_dest_id: dict[int, list[dict]] = {}
    filler_by_anchor_id: dict[int, list[dict]] = {}
    for day in cleaned_days:
        last_did_in_day = next(
            (a["destination_id"] for a in day["activities"] if isinstance(a.get("destination_id"), int)),
            first_grounded.destination_id,
        )
        for act in day["activities"]:
            did = act.get("destination_id")
            if isinstance(did, int) and did in by_id:
                unique_dests[did] = by_id[did]
                act_by_dest_id.setdefault(did, []).append(act)
                last_did_in_day = did
            else:
                filler_by_anchor_id.setdefault(last_did_in_day, []).append(act)

    if len(cleaned_days) >= 2 and len(unique_dests) >= 2 and _has_geo_violation(days_dests):
        plan = plan_multi_day_route(
            stops=[
                StopPlanInput(
                    destination_id=d.destination_id,
                    name=d.name,
                    lat=float(d.lat),
                    lng=float(d.lng),
                    island_group=getattr(d, "island_group", None),
                    stay_duration_type=getattr(d, "stay_duration_type", None) or "half_day",
                    must_visit=True,
                )
                for d in unique_dests.values()
            ],
            days=len(cleaned_days),
            pace="balanced",
            driving=True,
            network=network,
        )
        rebuilt_days: list[dict] = []
        for planned_day in plan.days:
            if not planned_day.stops:
                continue
            acts_for_day: list[dict] = []
            for stop in planned_day.stops:
                if stop.destination_id is not None:
                    acts_for_day.extend(act_by_dest_id.get(stop.destination_id, []))
                    acts_for_day.extend(filler_by_anchor_id.get(stop.destination_id, []))
            if not acts_for_day:
                continue
            lead_names = ", ".join(s.name for s in planned_day.stops[:2])
            rebuilt_days.append({
                "day": len(rebuilt_days) + 1,
                "title": f"Day {len(rebuilt_days) + 1} • {lead_names}",
                "summary": f"Explore {lead_names} without backtracking.",
                "activities": acts_for_day,
            })
        if rebuilt_days:
            cleaned_days = rebuilt_days

    grounded_coords = [
        (act["lat"], act["lng"])
        for day in cleaned_days
        for act in day["activities"]
        if isinstance(act.get("destination_id"), int)
        and isinstance(act.get("lat"), (int, float))
        and isinstance(act.get("lng"), (int, float))
    ]
    updated = {**draft, "days": cleaned_days}
    if cleaned_days:
        updated["days_count"] = len(cleaned_days)
    if grounded_coords:
        updated["center_lat"] = round(
            sum(lat for lat, _ in grounded_coords) / len(grounded_coords), 5
        )
        updated["center_lng"] = round(
            sum(lng for _, lng in grounded_coords) / len(grounded_coords), 5
        )

    # Scrub unsupported figures and claims in draft reply and activity descriptions.
    dest_support_by_place = {
        d.destination_id: _destination_support_text(
            d, accommodations=accommodations, transportations=transportations,
        )
        for d in destinations
    }
    name_by_id = {d.destination_id: d.name for d in destinations}
    dest_support_text = " ".join([request_text, *dest_support_by_place.values()]).strip()
    if isinstance(updated.get("reply"), str) and updated["reply"].strip():
        scrubbed_reply, _ = ground_figures(
            updated["reply"],
            dest_support_text,
            general_text=request_text,
            by_place=dest_support_by_place,
            names=catalog_pairs,
        )
        scrubbed_reply, _ = check_claims(
            scrubbed_reply,
            mode="enforce",
            message=request_text,
            support_by_place=dest_support_by_place,
            names=catalog_pairs,
            extra_support=request_text,
        )
        updated["reply"] = (
            _strip_grounding_notes(scrubbed_reply)
            or "Here is your Davao Region trip plan built from Lakbay's verified catalog."
        )
    for day in updated.get("days") or []:
        for act in day.get("activities") or []:
            desc = act.get("description")
            if isinstance(desc, str) and desc.strip():
                dest_id = act.get("destination_id")
                scoped_support = (
                    f"{request_text} {dest_support_by_place[dest_id]}".strip()
                    if isinstance(dest_id, int) and dest_id in dest_support_by_place
                    else dest_support_text
                )
                focus_msg = name_by_id.get(dest_id, request_text) if isinstance(dest_id, int) else request_text
                cleaned, _ = ground_figures(
                    desc,
                    scoped_support,
                    general_text=request_text,
                    by_place=dest_support_by_place,
                    names=catalog_pairs,
                )
                cleaned, _ = check_claims(
                    cleaned,
                    mode="enforce",
                    message=focus_msg,
                    support_by_place=dest_support_by_place,
                    names=catalog_pairs,
                    extra_support=request_text,
                )
                cleaned = _strip_grounding_notes(cleaned)
                act["description"] = cleaned or str(act.get("title") or "")
    return updated


def _scrub_itinerary_options(
    *,
    options: list[AIItineraryOption],
    destinations: list[Destination],
    request_text: str = "",
    accommodations: list[Any] | None = None,
    transportations: list[Any] | None = None,
) -> list[AIItineraryOption]:
    """Scrub free-text itinerary fields against catalog facts so tips/notes cannot hallucinate."""
    names = [(d.destination_id, d.name) for d in destinations]
    name_by_id = {d.destination_id: d.name for d in destinations}
    support_by_place = {
        d.destination_id: _destination_support_text(
            d, accommodations=accommodations, transportations=transportations,
        )
        for d in destinations
    }
    support_text = " ".join([request_text, *support_by_place.values()])

    def _clean(text: str | None, *, destination_id: int | None = None) -> str | None:
        if not text or not text.strip():
            return text
        if destination_id is not None and destination_id in support_by_place:
            scoped_support = f"{request_text} {support_by_place[destination_id]}"
            focus_msg = name_by_id[destination_id]
        else:
            scoped_support = support_text
            focus_msg = request_text
        cleaned, _ = ground_figures(
            text,
            scoped_support,
            general_text=request_text,
            by_place=support_by_place,
            names=names,
        )
        cleaned, _ = check_claims(
            cleaned,
            mode="enforce",
            message=focus_msg,
            support_by_place=support_by_place,
            names=names,
            extra_support=request_text,
        )
        cleaned = _strip_grounding_notes(cleaned)
        return cleaned or None

    cleaned_options: list[AIItineraryOption] = []
    for opt in options:
        new_days = []
        for day in opt.days:
            new_acts = [
                act.model_copy(
                    update={
                        "description": _clean(act.description, destination_id=act.destination_id)
                        or act.title,
                        "why_this_fits": _clean(
                            act.why_this_fits, destination_id=act.destination_id
                        ),
                        "local_tip": _clean(act.local_tip, destination_id=act.destination_id),
                        "notes": _clean(act.notes, destination_id=act.destination_id),
                    }
                )
                for act in day.activities
            ]
            new_days.append(day.model_copy(update={"activities": new_acts}))
        cleaned_options.append(opt.model_copy(update={"days": new_days}))
    return cleaned_options


def _itinerary_quality_warnings(
    *,
    destinations: list[Destination],
    transportations: list[Transportation],
    traveler_count: int,
    planning_preview: PlanningPreviewResponse | None,
) -> list[str]:
    warnings: list[str] = []
    for destination in destinations:
        if getattr(destination, "hours_verified_at", None) is None:
            warnings.append(
                f"Current opening hours for {destination.name} are not verified by Lakbay; "
                "confirm before traveling."
            )
        access_text = " ".join(
            part for part in (destination.description, destination.how_to_get_there) if part
        )
        if re.search(r"\b(ferry|boat)\b", access_text, flags=re.IGNORECASE):
            has_priced_ferry = any(
                transportation.destination_id == destination.destination_id
                and transportation.charging_unit is not None
                and re.search(
                    r"\b(ferry|boat)\b",
                    " ".join((transportation.vehicle_type, transportation.transport_mode)),
                    flags=re.IGNORECASE,
                )
                for transportation in transportations
            )
            if not has_priced_ferry:
                warnings.append(
                    f"The ferry or boat fare for {destination.name} has no selected "
                    "catalog rate with a known charging unit; confirm and add this cost."
                )

    if traveler_count > 1:
        warnings.append(
            f"AI costs are draft estimates; confirm the full cost for {traveler_count} travelers."
        )
    if planning_preview is None:
        warnings.append(
            "Travel times and visitor arrival access have not been checked against a route."
        )
    return warnings
