"""Free-tier SerpApi Google Hotels client ($0 plan, 250 searches/mo, no credit card)."""

from __future__ import annotations

from dataclasses import dataclass
from datetime import date, timedelta
from decimal import Decimal
import re
from typing import Any

import httpx

from app.core.config import get_settings

_TOKEN_RX = re.compile(r"[a-z0-9]+")
_GENERIC_HOSPITALITY_WORDS = frozenset({
    "hotel", "hotels", "resort", "resorts", "suites", "suite", "inn",
    "beach", "island", "davao", "city", "philippines", "by", "at", "the", "and",
})


def _distinctive_tokens(name: str) -> list[str]:
    tokens = _TOKEN_RX.findall(name.casefold())
    distinct = [t for t in tokens if t not in _GENERIC_HOSPITALITY_WORDS]
    return distinct or tokens


def score_hotel_name_match(target_name: str, candidate_name: str) -> float:
    """Compute conservative [0, 1] token overlap between catalog hotel and search result."""
    target_distinct = set(_distinctive_tokens(target_name))
    candidate_tokens = set(_TOKEN_RX.findall(candidate_name.casefold()))
    if not target_distinct or not candidate_tokens:
        return 0.0
    matched = sum(1 for tok in target_distinct if tok in candidate_tokens)
    base_score = matched / len(target_distinct)
    # Require candidate not to introduce conflicting unrelated hotel brand tokens unless full exact subset.
    cand_distinct = set(_distinctive_tokens(candidate_name))
    if cand_distinct and target_distinct == cand_distinct:
        return 1.0
    return round(base_score, 3)


def _extract_decimal_rate(rate_block: Any) -> tuple[Decimal | None, Decimal | None]:
    if not isinstance(rate_block, dict):
        return None, None
    extracted = rate_block.get("extracted_display_price") or rate_block.get("extracted_lowest")
    lowest = rate_block.get("extracted_lowest")
    display_dec = Decimal(str(round(float(extracted), 2))) if isinstance(extracted, (int, float)) and extracted > 0 else None
    lowest_dec = Decimal(str(round(float(lowest), 2))) if isinstance(lowest, (int, float)) and lowest > 0 else None
    return display_dec or lowest_dec, lowest_dec or display_dec


@dataclass(frozen=True)
class HotelRateMatch:
    matched_name: str
    score: float
    nightly_rate_php: Decimal
    lowest_rate_php: Decimal | None
    check_in_time: str | None
    check_out_time: str | None
    source_link: str | None


class SerpApiHotelsClient:
    """Async Google Hotels lookup via SerpApi (PHP currency, Davao Region PH)."""

    def __init__(self, *, http_client: httpx.AsyncClient | None = None) -> None:
        self._http_client = http_client

    async def lookup_hotel_rate(
        self,
        *,
        name: str,
        district: str | None = None,
        check_in: date | None = None,
    ) -> HotelRateMatch | None:
        settings = get_settings()
        api_key = (settings.serpapi_api_key or "").strip()
        if not api_key:
            return None

        start_date = check_in or (date.today() + timedelta(days=14))
        end_date = start_date + timedelta(days=1)
        area = (district or "Davao Region").strip()
        query = f"{name.strip()} {area} Philippines"
        params = {
            "engine": "google_hotels",
            "q": query,
            "check_in_date": start_date.isoformat(),
            "check_out_date": end_date.isoformat(),
            "adults": "2",
            "currency": "PHP",
            "gl": "ph",
            "hl": "en",
            "api_key": api_key,
        }

        if self._http_client is not None:
            response = await self._http_client.get(
                settings.serpapi_base_url,
                params=params,
                timeout=settings.serpapi_timeout_seconds,
            )
        else:
            async with httpx.AsyncClient(timeout=settings.serpapi_timeout_seconds) as client:
                response = await client.get(settings.serpapi_base_url, params=params)

        if response.status_code != 200:
            return None
        payload = response.json()
        if not isinstance(payload, dict):
            return None

        # SerpApi returns either a single `name` + `rate_per_night` detail payload or `properties` list.
        candidates: list[dict[str, Any]] = []
        if isinstance(payload.get("properties"), list):
            candidates.extend(row for row in payload["properties"] if isinstance(row, dict))
        if isinstance(payload.get("name"), str) and isinstance(payload.get("rate_per_night"), dict):
            candidates.insert(0, payload)

        best: HotelRateMatch | None = None
        for row in candidates:
            cand_name = str(row.get("name") or "").strip()
            if not cand_name:
                continue
            score = score_hotel_name_match(name, cand_name)
            display_php, lowest_php = _extract_decimal_rate(row.get("rate_per_night"))
            rate_php = lowest_php or display_php
            if rate_php is None or rate_php <= 0:
                continue
            if best is None or score > best.score:
                best = HotelRateMatch(
                    matched_name=cand_name,
                    score=score,
                    nightly_rate_php=rate_php,
                    lowest_rate_php=lowest_php,
                    check_in_time=str(row["check_in_time"]).strip() if row.get("check_in_time") else None,
                    check_out_time=str(row["check_out_time"]).strip() if row.get("check_out_time") else None,
                    source_link=str(row["link"]).strip() if row.get("link") else None,
                )
        return best
