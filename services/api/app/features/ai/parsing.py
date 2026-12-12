"""JSON extraction, validation, and salvage helpers for AI chat & trip drafts."""

import json
import re
from typing import Any

from pydantic import ValidationError

from app.features.ai.schemas import AIPlanningChatOutput, AIPlanningStateUpdates
from app.features.ai.validators import _repair_truncated_json
from app.features.destinations.region import region_status

_CHAT_RESPONSE_FIELD = re.compile(
    r'"chat_*response"\s*:\s*"((?:[^"\\]|\\.)*)"', re.DOTALL,
)

_CLAIMS_A_CHANGE = re.compile(
    r"\b(i(?:'ve|\s+have)?\s+(?:added|set|updated|saved|changed|chose|selected|booked|removed)"
    r"|(?:added|updated|saved|booked|removed)\s+(?:the|your|it|that|them|those)\b"
    r"|(?:has|have)\s+been\s+(?:added|updated|saved|booked|removed))",
    re.IGNORECASE,
)

CALLER_OWNED_SELECTION_FIELDS = frozenset({
    "selected_transport_option_ids",
    "selected_activity_option_ids",
    "selected_accommodation_ids",
    "cost_allowances",
    "transport_pricing",
    "accommodation_pricing",
    "age_pricing_rules",
    "route_preferences",
    "fuel_assumptions",
})

CHAT_JSON_RETRY_NUDGE = (
    "Your previous reply was not valid planning JSON or could not be used. "
    "Return ONLY one valid JSON object with keys `chat_response`, `state_updates`, "
    "`intent`, and `suggested_replies` (no markdown fences, no extra prose). "
    "Only include explicitly stated changes in `state_updates`, and never include "
    "selected_* or route_preferences fields."
)


def _is_caller_owned_selection_field(field_name: str) -> bool:
    return field_name in CALLER_OWNED_SELECTION_FIELDS or field_name.startswith("selected_")


def build_chat_json_retry_nudge_messages(
    messages: list[dict[str, str]],
) -> list[dict[str, str]]:
    return [
        *messages,
        {"role": "user", "content": CHAT_JSON_RETRY_NUDGE},
    ]


def _restore_line_breaks(text: str) -> str:
    """Some models double-escape line breaks, so travelers would see a literal "\\n"."""
    return text.replace("\\n", "\n")


def _strip_json_fence(content: str) -> str:
    value = content.strip()
    if value.startswith("```") and value.endswith("```"):
        value = value.split("\n", 1)[-1].rsplit("```", 1)[0].strip()
    elif "```" in value:
        fenced = re.search(r"```(?:json)?\s*(\{.*?\})\s*```", value, flags=re.DOTALL)
        if fenced:
            return fenced.group(1).strip()
    if not value.startswith("{") and "{" in value and "}" in value:
        start = value.find("{")
        end = value.rfind("}")
        if end > start:
            candidate = value[start : end + 1].strip()
            if '"chat_response"' in candidate:
                return candidate
    return value


def _salvage_reply(content: str) -> str | None:
    """The traveler-facing text from a model reply that is not valid planning JSON.

    Broken or cut-off JSON still holds a "chat_response" string; a plain-text reply
    is the answer itself. Anything else (empty, a bare JSON object, code) gives None
    and the caller keeps the generic fallback.
    """
    text = (content or "").strip()
    if not text:
        return None
    candidate: str | None = None
    try:
        loaded = json.loads(_strip_json_fence(text))
    except (TypeError, ValueError):
        loaded = None
    if isinstance(loaded, dict):
        if "chat_response" in loaded:
            updates = loaded.get("state_updates")
            if isinstance(updates, dict) and any(
                _is_caller_owned_selection_field(str(k)) for k in updates
            ):
                return None
            value = loaded.get("chat_response")
            candidate = value.strip() if isinstance(value, str) else None
        else:
            # A misspelt key such as "chat__response": the text is still the answer.
            key = next((k for k in loaded if re.fullmatch(r"chat_*response", str(k))), None)
            value = loaded.get(key) if key else None
            candidate = value.strip() if isinstance(value, str) else None
    elif loaded is not None:
        return None
    else:
        field = _CHAT_RESPONSE_FIELD.search(text)
        if field is not None:
            try:
                candidate = json.loads(f'"{field.group(1)}"').strip()
            except ValueError:
                return None
        elif text[0] not in "{[`" and '"state_updates"' not in text and len(text) <= 1500:
            candidate = text
    if not candidate or len(candidate) > 2000:
        return None
    # Nothing was saved, so never show text that says something was.
    if _CLAIMS_A_CHANGE.search(candidate):
        return None
    return _restore_line_breaks(candidate)


def _parse_planning_chat_output_detailed(
    content: str,
) -> tuple[AIPlanningChatOutput | None, list[str], bool, dict[str, Any]]:
    """Parse planning chat JSON, separating caller-owned selection rejections from benign fields."""
    cleaned = _strip_json_fence(content)
    try:
        return AIPlanningChatOutput.model_validate_json(cleaned), [], False, {}
    except ValidationError:
        pass

    repaired_from_truncation = False
    try:
        raw = json.loads(cleaned)
    except (TypeError, ValueError):
        raw = None
        if "{" in cleaned:
            raw = _repair_truncated_json(cleaned[cleaned.find("{"):])
            repaired_from_truncation = raw is not None
        if raw is None:
            return None, [], False, {}

    required = {"chat_response"}
    optional = {"state_updates", "intent", "suggested_replies", "place_query"}
    if not isinstance(raw, dict) or not required <= set(raw):
        return None, [], False, {}
    if set(raw) - (required | optional):
        # A stray top-level key (for example "tag") changes nothing, so it is ignored.
        raw = {key: value for key, value in raw.items() if key in required | optional}
        if not repaired_from_truncation:
            try:
                return AIPlanningChatOutput.model_validate(raw), [], False, {}
            except ValidationError:
                pass
    updates = raw.get("state_updates", {})
    if updates is None:
        updates = {}
    if not isinstance(updates, dict):
        return None, [], False, {}

    if any(_is_caller_owned_selection_field(str(field)) for field in updates):
        # Caller-owned selections are never silently accepted or ignored.
        return None, [], True, {}

    allowed_fields = set(AIPlanningStateUpdates.model_fields)
    stripped_benign = {
        field: value for field, value in updates.items() if field not in allowed_fields
    }
    filtered_updates = {
        field: value for field, value in updates.items() if field in allowed_fields
    }

    valid_updates: dict = {}
    rejected_fields: list[str] = []
    for field_name, value in filtered_updates.items():
        try:
            validated = AIPlanningStateUpdates.model_validate({field_name: value})
        except ValidationError:
            rejected_fields.append(field_name)
            continue
        valid_updates[field_name] = validated.model_dump(
            exclude_unset=True, mode="python",
        )[field_name]

    if repaired_from_truncation and not valid_updates:
        chat_text = raw.get("chat_response")
        if isinstance(chat_text, str) and _CLAIMS_A_CHANGE.search(chat_text):
            return None, [], False, {}

    try:
        output = AIPlanningChatOutput.model_validate({
            "chat_response": raw["chat_response"],
            "state_updates": valid_updates,
            "intent": raw.get("intent"),
            "place_query": raw.get("place_query"),
            "suggested_replies": raw.get("suggested_replies", []),
        })
    except ValidationError:
        return None, [], False, {}
    return output, rejected_fields, False, stripped_benign


def _parse_planning_chat_output(
    content: str,
) -> tuple[AIPlanningChatOutput | None, list[str]]:
    """Retain valid allowlisted fields when a sibling field has bad shape."""
    output, rejected_fields, _, _ = _parse_planning_chat_output_detailed(content)
    return output, rejected_fields


def _parse_trip_draft(content: str) -> dict | None:
    """The draft JSON, with off-region or unusable stop coordinates cleared."""
    try:
        draft = json.loads(_strip_json_fence(content))
    except (TypeError, ValueError):
        return None
    if not isinstance(draft, dict) or not str(draft.get("reply") or "").strip():
        return None
    days = draft.get("days")
    if not isinstance(days, list):
        draft["days"] = []
        draft["should_create_itinerary"] = False
        return draft
    for day in days:
        activities = day.get("activities") if isinstance(day, dict) else None
        for activity in activities if isinstance(activities, list) else []:
            if not isinstance(activity, dict):
                continue
            lat, lng = activity.get("lat"), activity.get("lng")
            numeric = (
                isinstance(lat, (int, float)) and isinstance(lng, (int, float))
                and not isinstance(lat, bool) and not isinstance(lng, bool)
            )
            # The Region XI outline, not a rectangle: a box also covers parts
            # of Cotabato, Bukidnon and Caraga.
            inside = numeric and region_status(lat, lng) == "inside"
            if not inside:
                # The app places a stop without coordinates by name instead of
                # pinning it somewhere wrong (or in the sea).
                activity["lat"] = None
                activity["lng"] = None
    return draft
