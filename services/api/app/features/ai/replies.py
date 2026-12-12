"""Traveler-facing reply formatting, sanitization, and recovery copy."""

import re
from decimal import Decimal
from typing import Any

from app.features.ai.conversation_stage import compute_stage
from app.features.ai.draft_grounding import _strip_grounding_notes
from app.features.ai.grounding import _SENTENCE_END, filter_sentences
from app.features.planning.schemas import PlanningState

_CATALOG_ID_LEAK = re.compile(r"\bcatalog\s+ids?\b", re.IGNORECASE)
_GENERIC_TIP_SENTENCE_RX = re.compile(
    r"^\s*(?:a\s+)?tip:\s+.*$",
    re.IGNORECASE,
)
_ASKS_FOR_TIPS_RX = re.compile(
    r"\b(?:tip|tips|advice|bring|pack|wear|crowd|when should|best time)\b",
    re.IGNORECASE,
)


def _sanitize_chat_response(text: str) -> str:
    """Normalize non-breaking punctuation and remove internal catalog-ID leaks."""
    if not text:
        return text
    cleaned = text.replace("\u2011", "-").replace("\u202f", " ")
    if _CATALOG_ID_LEAK.search(cleaned):
        kept: list[str] = []
        for sentence in re.split(r"(?<=[.!?])\s+", cleaned):
            s = sentence.strip()
            if not s or _CATALOG_ID_LEAK.search(s):
                continue
            kept.append(s)
        cleaned = " ".join(kept).strip()
    return cleaned


def _polish_discovery_reply(
    reply: str,
    *,
    message: str,
    cards: list[tuple[int, str]],
) -> str:
    """Keep discovery carousel replies free of generic tips and figure disclaimers."""
    text = _strip_grounding_notes(reply)
    if not _ASKS_FOR_TIPS_RX.search(message or ""):
        stripped, _ = filter_sentences(
            text,
            lambda sentence: bool(_GENERIC_TIP_SENTENCE_RX.match(sentence.strip())),
        )
        text = stripped.strip()
    sentences = [s for line in text.split("\n") for s in _SENTENCE_END.split(line) if s.strip()]
    only_questions = bool(sentences) and all(s.rstrip().endswith("?") for s in sentences)
    if not text or only_questions:
        names = [name.strip() for _, name in cards if name.strip()]
        if names:
            shown = (
                ", ".join(names[:-1]) + f" and {names[-1]}"
                if len(names) > 1
                else names[0]
            )
            lead = (
                f"Here is {shown} from our catalog — tap + Add on the card below to include it in your plan."
                if len(names) == 1
                else f"Here are {len(names)} places from our catalog: {shown}."
            )
            return f"{lead} {text}".strip() if only_questions else lead
    return text


def _format_peso(raw: object) -> str | None:
    try:
        amount = Decimal(str(raw).replace(",", "").strip())
    except Exception:
        return None
    if amount == amount.to_integral_value():
        return f"₱{int(amount):,}"
    return f"₱{amount:,.2f}".rstrip("0").rstrip(".")


def _dedupe_location_parts(location: object, district: object) -> str | None:
    parts: list[str] = []
    for raw in (location, district):
        if not isinstance(raw, str):
            continue
        text = raw.strip()
        if not text:
            continue
        text_l = text.lower()
        if any(text_l in existing.lower() for existing in parts):
            continue
        parts.append(text)
    return ", ".join(parts) if parts else None


def _format_picked_names(names: list[str]) -> str:
    if not names:
        return "your picks"
    if len(names) == 1:
        return names[0]
    if len(names) == 2:
        return f"{names[0]} and {names[1]}"
    return ", ".join(names[:-1]) + f", and {names[-1]}"


def _format_rag_rescue_reply(rag_matches: list[Any]) -> str | None:
    """Format verified catalog records from RAG matches when all live LLMs hit 429."""
    lines: list[str] = []
    for match in rag_matches[:3]:
        payload = getattr(match, "payload", None)
        if not isinstance(payload, dict) or not payload:
            continue
        source = getattr(match, "source", "")
        title = str(payload.get("name") or getattr(match, "title", "") or "").strip()
        if not title:
            continue
        if source == "destination":
            details: list[str] = []
            if loc := _dedupe_location_parts(payload.get("location"), payload.get("district")):
                details.append(loc)
            if isinstance(cat := payload.get("category"), str) and cat.strip():
                details.append(cat.strip())
            if isinstance(hours := payload.get("operating_hours"), str) and hours.strip():
                details.append(f"Hours: {hours.strip()}")
            if isinstance(fee := payload.get("entrance_fee"), str) and fee.strip():
                details.append(f"Entrance: {fee.strip()}")
            elif (cost := _format_peso(payload.get("estimated_cost"))) is not None:
                details.append(f"Est. cost: {cost}")
            lines.append(f"- {title}" + (f" ({' · '.join(details)})" if details else ""))
        elif source == "accommodation":
            dest = str(payload.get("destination_name") or "").strip()
            parts = [
                str(p).strip()
                for p in (payload.get("room_type"),)
                if isinstance(p, str) and p.strip()
            ]
            if (price := _format_peso(payload.get("price"))) is not None:
                parts.append(price)
            suffix = f" at {dest}" if dest and dest.lower() not in title.lower() else ""
            lines.append(f"- {title}{suffix}" + (f" ({' · '.join(parts)})" if parts else ""))
        elif source == "transportation":
            dest = str(payload.get("destination_name") or "").strip()
            parts: list[str] = []
            if (price := _format_peso(payload.get("price"))) is not None:
                parts.append(price)
            if isinstance(dur := payload.get("duration_text"), str) and dur.strip():
                parts.append(dur.strip())
            suffix = f" for {dest}" if dest and dest.lower() not in title.lower() else ""
            lines.append(f"- {title}{suffix}" + (f" ({' · '.join(parts)})" if parts else ""))
    if not lines:
        return None
    return "Here is what Lakbay's Davao guide has for that:\n" + "\n".join(lines)


def _build_recovery_reply(
    state: PlanningState,
    *,
    caller_selection_rejected: bool = False,
) -> str:
    next_q = compute_stage(state).next_question
    if caller_selection_rejected:
        base = (
            "I can't change your selected transport, accommodation, or route options "
            "from chat — your current preview is unchanged. Use the preview controls "
            "below to adjust those, or tell me what else to update."
        )
    else:
        base = (
            "I couldn't safely update your plan from that response, so your saved "
            "details are unchanged. Try stating one detail directly (for example: "
            "'3 travelers', '2 days, 1 night', or 'budget 5000') or use the "
            "preview controls."
        )
    return f"{base} {next_q}" if next_q else base


def _refusal_reply(
    shape_fields: list[str],
    unconfirmed_fields: list[str],
    *,
    origin_label: str | None,
    next_question: str | None,
) -> str:
    """What to say when some proposed details were not saved.

    A detail the model guessed is simply not assumed. A detail the traveler gave
    that could not be saved is named, with a way to set it. Either way the
    conversation moves on to the next question the plan really needs.
    """
    labels = {
        "origin": "starting place",
        "destination_ids": "destination",
        "total_budget": "budget",
        "budget_scope": "budget scope",
        "traveler_count": "traveler count",
        "day_count": "day count",
        "interests": "travel interests",
    }
    parts: list[str] = []
    if unconfirmed_fields:
        assumed = []
        if "night_count" in unconfirmed_fields:
            assumed.append("an overnight stay")
        if "return_to_origin" in unconfirmed_fields:
            assumed.append(f"whether you'll return to {origin_label or 'your starting place'}")
        parts.append(
            f"I haven't assumed {' or '.join(assumed)}; you can set that in the plan review."
        )
    if shape_fields:
        names = ", ".join(labels.get(field, field.replace("_", " ")) for field in shape_fields)
        parts.append(
            f"I couldn't save your {names}. Please try again or set it in the plan review."
        )
    if next_question:
        parts.append(next_question)
    return " ".join(parts)
