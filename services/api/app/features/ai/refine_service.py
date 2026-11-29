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
        response = await groq_client.chat_completion(
            model=selection.model_id,
            messages=messages,
            response_format=ITINERARY_REFINE_RESPONSE_FORMAT,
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
        repaired = _repair_truncated_json(raw_text)
        try:
            parsed = json.loads(repaired)
        except json.JSONDecodeError as exc:
            raise LakbayAPIError(
                "AI returned an unreadable refinement draft. Please try again.",
                code="ai_invalid_refine_output",
                status_code=status.HTTP_502_BAD_GATEWAY,
            ) from exc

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
