"""Non-destructive scoped AI itinerary refinement service.

Supports refining a single day, swapping a stop, adjusting pace/budget, or
applying a free-form traveler instruction while strictly preserving user-pinned
stops (`is_pinned == True`) and returning a before/after preview without
mutating the database.
"""

from __future__ import annotations

import json
from decimal import Decimal
from typing import Any

from fastapi import status
from pydantic import ValidationError
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import get_settings
from app.core.exceptions import LakbayAPIError
from app.features.ai.claims import CLAIM_NOTE, check_claims
from app.features.ai.grounding import FIGURE_NOTE, NO_DATA_ANSWER, ground_figures
from app.features.ai.repository import AIItineraryRepository
from app.features.ai.schemas import (
    AIItineraryActivity,
    AIItineraryDay,
    AIItineraryRefineRequest,
    AIItineraryRefineResponse,
)
from app.features.ai.validators import _repair_truncated_json
from app.features.users.models import User
from app.integrations.groq.client import GroqClient
from app.integrations.groq.errors import GroqClientError, GroqRateLimitError
from app.integrations.groq.itinerary_schema import ITINERARY_REFINE_RESPONSE_FORMAT
from app.integrations.groq.model_selector import select_primary_model


def _build_refine_messages(
    data: AIItineraryRefineRequest,
    catalog_places: list[dict[str, Any]],
) -> list[dict[str, str]]:
    pinned_summary = [
        {
            "day": day.day,
            "time": act.time,
            "title": act.title,
            "destination_id": act.destination_id,
        }
        for day in data.days
        for act in day.activities
        if act.is_pinned
    ]
    system_prompt = (
        "You are Lakbay's Davao Region itinerary editor. "
        "Return ONLY ONE JSON object matching the schema with `change_summary` and `days`. "
        "Never drop or rename any activity in `pinned_stops`. "
        "Use only destination_id values from `catalog_places` or null for meals/rest/transit. "
        "Costs are AI draft estimates (numeric strings with 2 decimals), never verified catalog prices."
    )
    user_payload = {
        "task": "Refine the itinerary according to the requested scope and instruction.",
        "scope": data.scope,
        "instruction": data.instruction,
        "target_day_number": data.target_day_number,
        "target_activity_index": data.target_activity_index,
        "pace": data.pace,
        "total_budget": str(data.total_budget) if data.total_budget is not None else None,
        "traveler_count": data.traveler_count,
        "rules": [
            f"Return all {len(data.days)} days in ascending order.",
            "Every stop listed in `pinned_stops` MUST remain on the same day with its exact title, time, and destination_id.",
            "If `scope` is 'day' or 'stop' and `target_day_number` is set, modify ONLY that day and copy all other days unchanged.",
            "Include realistic `duration_minutes`, `category` ('sightseeing'|'food'|'transit'|'stay'|'rest'), `transit_buffer_minutes`, `why_this_fits`, and `local_tip`.",
            "Keep `change_summary` concise (1-2 plain-English sentences describing what changed).",
        ],
        "pinned_stops": pinned_summary,
        "current_days": [day.model_dump(mode="json") for day in data.days],
        "catalog_places": catalog_places,
    }
    return [
        {"role": "system", "content": system_prompt},
        {"role": "user", "content": json.dumps(user_payload, ensure_ascii=False)},
    ]


def _sum_days_cost(days: list[AIItineraryDay]) -> Decimal:
    return sum(
        (act.estimated_cost for day in days for act in day.activities),
        Decimal("0.00"),
    )


def _enforce_scope_and_pins(
    *,
    before_days: list[AIItineraryDay],
    candidate_days: list[AIItineraryDay],
    scope: str,
    target_day_number: int | None,
) -> tuple[list[AIItineraryDay], list[str]]:
    """Deterministically guarantee scope isolation and pinned-stop preservation."""
    candidate_by_day = {day.day: day for day in candidate_days}
    final_days: list[AIItineraryDay] = []
    preserved_pins: list[str] = []

    for orig_day in before_days:
        if (
            scope in ("day", "stop")
            and target_day_number is not None
            and orig_day.day != target_day_number
        ):
            final_days.append(orig_day)
            for act in orig_day.activities:
                if act.is_pinned:
                    preserved_pins.append(act.title)
            continue

        new_day = candidate_by_day.get(orig_day.day)
        if new_day is None:
            final_days.append(orig_day)
            for act in orig_day.activities:
                if act.is_pinned:
                    preserved_pins.append(act.title)
            continue

        orig_pinned = [act for act in orig_day.activities if act.is_pinned]
        merged_activities = list(new_day.activities)
        for pinned in orig_pinned:
            preserved_pins.append(pinned.title)
            match_idx = next(
                (
                    i
                    for i, act in enumerate(merged_activities)
                    if act.title.strip().lower() == pinned.title.strip().lower()
                ),
                None,
            )
            if match_idx is not None:
                merged_activities[match_idx] = merged_activities[match_idx].model_copy(
                    update={"is_pinned": True}
                )
            else:
                merged_activities.insert(0, pinned)

        final_days.append(new_day.model_copy(update={"activities": merged_activities}))

    return final_days, preserved_pins


def _scrub_optional_text(
    text: str | None,
    *,
    support_text: str,
    support_by_place: dict[int, str],
    names: list[tuple[int, str]],
    general_text: str,
    destination_id: int | None = None,
    name_by_id: dict[int, str] | None = None,
) -> str | None:
    if not text or not text.strip():
        return text
    if destination_id is not None and destination_id in support_by_place:
        scoped_support = f"{general_text} {support_by_place[destination_id]}"
        focus_msg = (name_by_id or {}).get(destination_id, general_text)
    else:
        scoped_support = support_text
        focus_msg = general_text
    cleaned, _ = ground_figures(
        text,
        scoped_support,
        general_text=general_text,
        by_place=support_by_place,
        names=names,
    )
    cleaned, _ = check_claims(
        cleaned,
        mode="enforce",
        message=focus_msg,
        support_by_place=support_by_place,
        names=names,
        extra_support=general_text,
    )
    # Strip boilerplate disclaimer tails inside compact activity fields
    cleaned = (
        cleaned.replace(NO_DATA_ANSWER, "")
        .replace(FIGURE_NOTE, "")
        .replace(CLAIM_NOTE, "")
        .strip()
    )
    return cleaned or None


def _ground_refined_days(
    days: list[AIItineraryDay],
    *,
    valid_dest_ids: set[int],
    support_text: str,
    support_by_place: dict[int, str],
    names: list[tuple[int, str]],
    general_text: str,
) -> list[AIItineraryDay]:
    """Enforce catalog-ID validity, non-negative costs, and claim/figure grounding."""
    name_by_id = dict(names)
    grounded_days: list[AIItineraryDay] = []
    for day in days:
        clean_acts: list[AIItineraryActivity] = []
        for act in day.activities:
            dest_id = act.destination_id
            if dest_id is not None and dest_id not in valid_dest_ids:
                if act.category in ("food", "transit", "stay", "rest"):
                    dest_id = None
                else:
                    # Drop fabricated sightseeing stop with unknown catalog destination_id
                    continue
            cost = act.estimated_cost if act.estimated_cost >= Decimal("0.00") else Decimal("0.00")
            clean_acts.append(
                act.model_copy(
                    update={
                        "destination_id": dest_id,
                        "estimated_cost": cost,
                        "description": _scrub_optional_text(
                            act.description,
                            support_text=support_text,
                            support_by_place=support_by_place,
                            names=names,
                            general_text=general_text,
                            destination_id=dest_id,
                            name_by_id=name_by_id,
                        )
                        or act.title,
                        "why_this_fits": _scrub_optional_text(
                            act.why_this_fits,
                            support_text=support_text,
                            support_by_place=support_by_place,
                            names=names,
                            general_text=general_text,
                            destination_id=dest_id,
                            name_by_id=name_by_id,
                        ),
                        "local_tip": _scrub_optional_text(
                            act.local_tip,
                            support_text=support_text,
                            support_by_place=support_by_place,
                            names=names,
                            general_text=general_text,
                            destination_id=dest_id,
                            name_by_id=name_by_id,
                        ),
                        "notes": _scrub_optional_text(
                            act.notes,
                            support_text=support_text,
                            support_by_place=support_by_place,
                            names=names,
                            general_text=general_text,
                            destination_id=dest_id,
                            name_by_id=name_by_id,
                        ),
                    }
                )
            )
        grounded_days.append(day.model_copy(update={"activities": clean_acts}))
    return grounded_days


async def refine_itinerary_preview(
    *,
    session: AsyncSession,
    groq_client: GroqClient,
    user: User,
    data: AIItineraryRefineRequest,
) -> AIItineraryRefineResponse:
    """Calls Groq to generate a scoped refinement preview without mutating DB."""
    settings = get_settings()
    repo = AIItineraryRepository(session)

    dest_ids = list(
        dict.fromkeys(
            [
                *data.destination_ids,
                *(
                    act.destination_id
                    for day in data.days
                    for act in day.activities
                    if act.destination_id is not None
                ),
            ]
        )
    )
    destinations = (
        await repo.list_active_destinations_by_ids(dest_ids) if dest_ids else []
    )
    catalog_places = [
        {
            "destination_id": d.destination_id,
            "name": d.name,
            "category": d.category,
            "location": d.location,
            "district": getattr(d, "district", None),
            "operating_hours": getattr(d, "operating_hours", None),
            "entrance_fee": getattr(d, "entrance_fee", None),
        }
        for d in destinations
    ]

    selection = select_primary_model(settings=settings, model_role="default")
    messages = _build_refine_messages(data, catalog_places)

    try:
        response = await groq_client.create_chat_completion(
            model=selection.model_id,
            messages=messages,
            response_format=ITINERARY_REFINE_RESPONSE_FORMAT,
            provider=selection.provider,
        )
    except GroqRateLimitError as exc:
        raise LakbayAPIError(
            "AI refinement is temporarily busy. Please try again in a moment.",
            code="ai_rate_limited",
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
        ) from exc
    except GroqClientError as exc:
        raise LakbayAPIError(
            "Could not generate an AI refinement preview right now.",
            code="ai_provider_error",
            status_code=status.HTTP_502_BAD_GATEWAY,
        ) from exc

    raw_text = (response.content or "").strip()
    try:
        parsed = json.loads(raw_text)
    except json.JSONDecodeError:
        parsed = _repair_truncated_json(raw_text)
        if not isinstance(parsed, dict):
            raise LakbayAPIError(
                "AI returned an unreadable refinement draft. Please try again.",
                code="ai_invalid_refine_output",
                status_code=status.HTTP_502_BAD_GATEWAY,
            )

    if not isinstance(parsed, dict):
        raise LakbayAPIError(
            "AI returned an unreadable refinement draft. Please try again.",
            code="ai_invalid_refine_output",
            status_code=status.HTTP_502_BAD_GATEWAY,
        )

    try:
        raw_days = parsed.get("days") or []
        candidate_days = [AIItineraryDay.model_validate(item) for item in raw_days]
        change_summary = str(parsed.get("change_summary") or "Updated itinerary preview.").strip()
    except (AttributeError, TypeError, ValidationError) as exc:
        raise LakbayAPIError(
            "AI refinement preview failed validation. Please try again.",
            code="ai_invalid_refine_output",
            status_code=status.HTTP_502_BAD_GATEWAY,
        ) from exc

    valid_dest_ids = {d.destination_id for d in destinations}
    names = [(d.destination_id, d.name) for d in destinations]
    support_by_place = {
        d.destination_id: " ".join(
            str(v)
            for v in (
                d.name,
                d.category,
                d.location,
                getattr(d, "district", None),
                getattr(d, "operating_hours", None),
                getattr(d, "entrance_fee", None),
                getattr(d, "description", None),
            )
            if v is not None
        )
        for d in destinations
    }
    general_text = " ".join(
        str(v)
        for v in (
            data.instruction,
            data.total_budget,
            data.traveler_count,
            *(act.title for day in data.days for act in day.activities),
            *(act.estimated_cost for day in data.days for act in day.activities),
        )
        if v is not None
    )
    support_text = " ".join([general_text, *support_by_place.values()])

    candidate_days = _ground_refined_days(
        candidate_days,
        valid_dest_ids=valid_dest_ids,
        support_text=support_text,
        support_by_place=support_by_place,
        names=names,
        general_text=general_text,
    )
    change_summary = (
        _scrub_optional_text(
            change_summary,
            support_text=support_text,
            support_by_place=support_by_place,
            names=names,
            general_text=general_text,
        )
        or "Updated itinerary preview."
    )

    after_days, preserved_pins = _enforce_scope_and_pins(
        before_days=data.days,
        candidate_days=candidate_days,
        scope=data.scope,
        target_day_number=data.target_day_number,
    )

    before_total = _sum_days_cost(data.days)
    after_total = _sum_days_cost(after_days)

    return AIItineraryRefineResponse(
        scope=data.scope,
        change_summary=change_summary,
        before_days=data.days,
        after_days=after_days,
        before_total_cost=before_total,
        after_total_cost=after_total,
        cost_delta=after_total - before_total,
        preserved_pinned_titles=preserved_pins,
        model_id=selection.model_id,
    )
