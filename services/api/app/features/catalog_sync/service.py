from __future__ import annotations

import asyncio
from datetime import datetime, timedelta, timezone
from decimal import Decimal
import logging
from typing import Any, Literal

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import get_settings
from app.core.exceptions import LakbayAPIError
from app.features.accommodations.models import Accommodation
from app.features.catalog_sync.models import CatalogSyncPolicy
from app.features.catalog_sync.schemas import (
    CatalogSyncAnomaly,
    CatalogSyncPolicyUpdate,
    CatalogSyncRunResult,
    CatalogSyncStatusResponse,
)
from app.features.destinations.models import Destination
from app.features.transportations.models import Transportation  # noqa: F401
from app.integrations.osm.client import OSMClient
from app.integrations.serpapi.client import HotelRateMatch, SerpApiHotelsClient

STAY_CATEGORIES = frozenset({"hotel", "resort", "beach resort"})
logger = logging.getLogger("app.catalog_sync")


def _utcnow() -> datetime:
    return datetime.now(timezone.utc)


def _ensure_utc(value: datetime | None) -> datetime | None:
    if value is None:
        return None
    return value.replace(tzinfo=timezone.utc) if value.tzinfo is None else value.astimezone(timezone.utc)


def _format_osm_hours(raw_hours: str | None) -> str | None:
    text = (raw_hours or "").strip()
    if not text:
        return None
    if text == "24/7":
        return "Open 24 hours"
    return text[:250]


def _format_osm_fee(tags: dict[str, Any]) -> str | None:
    fee = str(tags.get("fee") or "").strip().lower()
    charge = str(tags.get("charge") or "").strip()
    if charge:
        return charge[:250]
    if fee == "no":
        return "Free admission"
    return None


def _apply_stay_rate(
    stay: Destination,
    acc: Accommodation | None,
    new_rate: Decimal,
    *,
    now: datetime,
    check_in_time: str | None = None,
    check_out_time: str | None = None,
    source_link: str | None = None,
) -> None:
    """Apply a verified nightly PHP rate across Destination and its primary room."""
    normalized = new_rate.quantize(Decimal("0.01"))
    if acc is not None:
        acc.price = normalized
    stay.estimated_cost = normalized
    stay.overnight_fee = f"From PHP {float(normalized):,.2f} / night"
    if not (stay.operating_hours and stay.operating_hours.strip()) and check_in_time:
        checkout = f", Check-out: {check_out_time}" if check_out_time else ""
        stay.operating_hours = f"Check-in: {check_in_time}{checkout}"[:250]
    if source_link and not (stay.fees_source_url and stay.fees_source_url.strip()):
        stay.fees_source_url = source_link[:2048]
    stay.fees_verified_at = now


class CatalogSyncService:
    """Central DB-cached price and hours refresh coordinator ($0/mo free tiers only)."""

    def __init__(
        self,
        session: AsyncSession,
        *,
        serpapi_client: SerpApiHotelsClient | None = None,
        osm_client: OSMClient | None = None,
    ) -> None:
        self.session = session
        self.serpapi_client = serpapi_client or SerpApiHotelsClient()
        self.osm_client = osm_client or OSMClient()

    async def get_or_create_policy(self) -> CatalogSyncPolicy:
        result = await self.session.execute(
            select(CatalogSyncPolicy).where(CatalogSyncPolicy.policy_id == 1)
        )
        policy = result.scalar_one_or_none()
        if policy is None:
            policy = CatalogSyncPolicy(
                policy_id=1,
                sync_interval_days=30,
                serpapi_enabled=True,
                osm_enabled=True,
                max_calls_per_run=45,
                max_price_delta_pct=50,
            )
            self.session.add(policy)
            await self.session.flush()
        return policy

    def _status_payload(self, policy: CatalogSyncPolicy) -> CatalogSyncStatusResponse:
        settings = get_settings()
        last_utc = _ensure_utc(policy.last_run_at)
        next_due = (
            last_utc + timedelta(days=policy.sync_interval_days)
            if last_utc is not None
            else None
        )
        return CatalogSyncStatusResponse(
            sync_interval_days=policy.sync_interval_days,
            serpapi_enabled=policy.serpapi_enabled,
            osm_enabled=policy.osm_enabled,
            max_calls_per_run=policy.max_calls_per_run,
            max_price_delta_pct=policy.max_price_delta_pct,
            serpapi_configured=bool((settings.serpapi_api_key or "").strip()),
            serpapi_monthly_call_budget=settings.serpapi_monthly_call_budget,
            last_run_at=last_utc,
            next_due_at=next_due,
            last_run_status=policy.last_run_status,
            last_run_summary=policy.last_run_summary,
        )

    async def get_status(self) -> CatalogSyncStatusResponse:
        policy = await self.get_or_create_policy()
        await self.session.commit()
        return self._status_payload(policy)

    async def update_policy(
        self,
        data: CatalogSyncPolicyUpdate,
        *,
        admin_user_id: int | None = None,
    ) -> CatalogSyncStatusResponse:
        policy = await self.get_or_create_policy()
        updates = data.model_dump(exclude_unset=True)
        for key, value in updates.items():
            if value is not None:
                setattr(policy, key, value)
        if admin_user_id is not None:
            policy.updated_by = admin_user_id
        await self.session.commit()
        await self.session.refresh(policy)
        return self._status_payload(policy)

    async def run_sync(
        self,
        *,
        dry_run: bool = False,
        force: bool = False,
        source: Literal["all", "serpapi", "osm"] = "all",
        max_calls: int | None = None,
        stale_days: int | None = None,
        admin_user_id: int | None = None,
    ) -> CatalogSyncRunResult:
        policy = await self.get_or_create_policy()
        settings = get_settings()
        now = _utcnow()
        last_utc = _ensure_utc(policy.last_run_at)
        next_due = (
            last_utc + timedelta(days=policy.sync_interval_days)
            if last_utc is not None
            else None
        )
        serpapi_configured = bool((settings.serpapi_api_key or "").strip())

        if not force and not dry_run and next_due is not None and now < next_due:
            return CatalogSyncRunResult(
                status="skipped_within_interval",
                message=(
                    f"Within {policy.sync_interval_days}-day sync interval cooldown; "
                    f"next scheduled refresh is on {next_due.date().isoformat()}."
                ),
                started_at=now,
                next_due_at=next_due,
                serpapi_configured=serpapi_configured,
                serpapi_calls_made=0,
                osm_queries_made=0,
            )

        effective_stale_days = (
            stale_days if stale_days is not None else policy.sync_interval_days
        )
        stale_cutoff = now - timedelta(days=effective_stale_days)
        call_budget = min(
            max_calls or policy.max_calls_per_run,
            settings.serpapi_monthly_call_budget,
        )

        dests = list(
            (
                await self.session.execute(
                    select(Destination)
                    .where(Destination.is_active.is_(True))
                    .order_by(Destination.destination_id)
                )
            )
            .scalars()
            .all()
        )
        acc_rows = list(
            (
                await self.session.execute(
                    select(Accommodation)
                    .where(Accommodation.is_available.is_(True))
                    .order_by(Accommodation.price.asc(), Accommodation.accommodation_id.asc())
                )
            )
            .scalars()
            .all()
        )
        primary_acc_by_dest: dict[int, Accommodation] = {}
        for acc in acc_rows:
            primary_acc_by_dest.setdefault(acc.destination_id, acc)

        serpapi_calls_made = 0
        osm_queries_made = 0
        stays_updated = 0
        osm_updated = 0
        skipped_fresh = 0
        low_confidence: list[dict[str, Any]] = []
        anomalies: list[CatalogSyncAnomaly] = []
        updated_items: list[dict[str, Any]] = []

        if source in {"all", "serpapi"} and policy.serpapi_enabled and serpapi_configured:
            stays_to_check: list[Destination] = []
            for d in dests:
                if (d.category or "").strip().lower() not in STAY_CATEGORIES:
                    continue
                verified_at = _ensure_utc(d.fees_verified_at)
                if not force and verified_at is not None and verified_at >= stale_cutoff:
                    skipped_fresh += 1
                    continue
                if len(stays_to_check) >= call_budget:
                    break
                stays_to_check.append(d)

            semaphore = asyncio.Semaphore(6)

            async def _fetch_stay(stay: Destination) -> tuple[Destination, HotelRateMatch | None]:
                async with semaphore:
                    try:
                        match = await self.serpapi_client.lookup_hotel_rate(
                            name=stay.name,
                            district=stay.district,
                        )
                        return stay, match
                    except Exception as exc:
                        logger.warning("SerpApi lookup error for %s: %s", stay.name, exc)
                        return stay, None

            stay_results = await asyncio.gather(*(_fetch_stay(stay) for stay in stays_to_check))
            serpapi_calls_made = len(stay_results)

            for stay, match in stay_results:
                if match is None:
                    low_confidence.append({
                        "destination_id": stay.destination_id,
                        "name": stay.name,
                        "reason": "no_rate_returned",
                    })
                    continue
                if match.score < 0.75:
                    low_confidence.append({
                        "destination_id": stay.destination_id,
                        "name": stay.name,
                        "matched_name": match.matched_name,
                        "score": match.score,
                        "reason": "low_name_confidence",
                    })
                    continue

                acc = primary_acc_by_dest.get(stay.destination_id)
                old_rate = (
                    acc.price
                    if acc is not None and acc.price > 0
                    else (
                        stay.estimated_cost
                        if stay.estimated_cost is not None and stay.estimated_cost > 0
                        else None
                    )
                )
                new_rate = match.nightly_rate_php
                if old_rate is not None and old_rate > 0:
                    delta_ratio = abs(new_rate - old_rate) / old_rate
                    delta_pct = round(float(delta_ratio * 100), 1)
                    if delta_pct > policy.max_price_delta_pct:
                        anomalies.append(
                            CatalogSyncAnomaly(
                                destination_id=stay.destination_id,
                                name=stay.name,
                                old_price=str(old_rate),
                                new_price=str(new_rate),
                                delta_pct=delta_pct,
                                reason=(
                                    f"Price swing of {delta_pct}% exceeds "
                                    f"{policy.max_price_delta_pct}% guard threshold."
                                ),
                            )
                        )
                        continue

                stays_updated += 1
                updated_items.append({
                    "destination_id": stay.destination_id,
                    "name": stay.name,
                    "source": "serpapi_google_hotels",
                    "old_price": str(old_rate) if old_rate is not None else None,
                    "new_price": str(new_rate),
                })
                if not dry_run:
                    _apply_stay_rate(
                        stay,
                        acc,
                        new_rate,
                        now=now,
                        check_in_time=match.check_in_time,
                        check_out_time=match.check_out_time,
                        source_link=match.source_link,
                    )

        if source in {"all", "osm"} and policy.osm_enabled:
            attractions_to_check = [
                d
                for d in dests
                if (d.category or "").strip().lower() not in STAY_CATEGORIES
                and (
                    not (d.operating_hours and d.operating_hours.strip())
                    or not (d.entrance_fee and d.entrance_fee.strip())
                )
            ][:15]
            for attr in attractions_to_check:
                osm_queries_made += 1
                try:
                    elements = await self.osm_client.search(
                        name=attr.name,
                        lat=attr.lat,
                        lng=attr.lng,
                        radius_m=400,
                    )
                except LakbayAPIError as exc:
                    logger.info("OSM sync skipped for %s: %s", attr.name, exc.message)
                    break
                tags: dict[str, Any] = {}
                for row in elements:
                    row_tags = row.get("tags")
                    if isinstance(row_tags, dict) and row_tags:
                        tags = row_tags
                        break
                if not tags:
                    continue
                hours_val = _format_osm_hours(tags.get("opening_hours"))
                fee_val = _format_osm_fee(tags)
                changed_fields: list[str] = []
                if hours_val and not (attr.operating_hours and attr.operating_hours.strip()):
                    changed_fields.append("operating_hours")
                    if not dry_run:
                        attr.operating_hours = hours_val
                        attr.hours_verified_at = now
                        if not (attr.hours_source_url and attr.hours_source_url.strip()):
                            attr.hours_source_url = "https://www.openstreetmap.org/"
                if fee_val and not (attr.entrance_fee and attr.entrance_fee.strip()):
                    changed_fields.append("entrance_fee")
                    if not dry_run:
                        attr.entrance_fee = fee_val
                        attr.fees_verified_at = now
                        if not (attr.fees_source_url and attr.fees_source_url.strip()):
                            attr.fees_source_url = "https://www.openstreetmap.org/"
                if changed_fields:
                    osm_updated += 1
                    updated_items.append({
                        "destination_id": attr.destination_id,
                        "name": attr.name,
                        "source": "osm_overpass",
                        "fields": changed_fields,
                    })

        status_label: Literal["completed", "dry_run"] = "dry_run" if dry_run else "completed"
        summary_msg = (
            f"SerpApi: {serpapi_calls_made} calls ({stays_updated} updated, "
            f"{len(anomalies)} flagged); OSM: {osm_queries_made} checks ({osm_updated} updated)."
        )
        if not serpapi_configured and source in {"all", "serpapi"} and policy.serpapi_enabled:
            summary_msg = (
                f"SERPAPI_API_KEY not set (SerpApi skipped); "
                f"OSM: {osm_queries_made} checks ({osm_updated} updated)."
            )

        result_obj = CatalogSyncRunResult(
            status=status_label,
            message=summary_msg,
            started_at=now,
            next_due_at=now + timedelta(days=policy.sync_interval_days),
            serpapi_configured=serpapi_configured,
            serpapi_calls_made=serpapi_calls_made,
            osm_queries_made=osm_queries_made,
            stays_updated=stays_updated,
            osm_updated=osm_updated,
            skipped_fresh=skipped_fresh,
            low_confidence_skipped=low_confidence,
            flagged_anomalies=anomalies,
            updated_items=updated_items,
        )

        if not dry_run:
            policy.last_run_at = now
            policy.last_run_status = status_label
            policy.last_run_summary = result_obj.model_dump(mode="json")
            if admin_user_id is not None:
                policy.updated_by = admin_user_id
            await self.session.commit()

        return result_obj

    async def resolve_anomaly(
        self,
        destination_id: int,
        *,
        action: Literal["apply", "dismiss"],
        override_price: Decimal | None = None,
        admin_user_id: int | None = None,
    ) -> CatalogSyncStatusResponse:
        policy = await self.get_or_create_policy()
        now = _utcnow()
        summary = (
            dict(policy.last_run_summary)
            if isinstance(policy.last_run_summary, dict)
            else None
        )
        flagged = (
            [dict(row) for row in summary.get("flagged_anomalies", []) if isinstance(row, dict)]
            if summary is not None
            else []
        )
        matching = next(
            (row for row in flagged if row.get("destination_id") == destination_id),
            None,
        )

        if action == "apply":
            stay = await self.session.get(Destination, destination_id)
            if stay is None:
                raise LakbayAPIError(
                    "Destination not found.",
                    code="destination_not_found",
                    status_code=404,
                )

            target_rate = override_price
            if target_rate is None and matching is not None and matching.get("new_price") is not None:
                try:
                    target_rate = Decimal(str(matching["new_price"]))
                except Exception:
                    target_rate = None
            if target_rate is None or target_rate <= 0:
                raise LakbayAPIError(
                    "A positive price or flagged anomaly suggestion is required to apply.",
                    code="invalid_anomaly_price",
                    status_code=422,
                )

            acc_res = await self.session.execute(
                select(Accommodation)
                .where(
                    Accommodation.destination_id == destination_id,
                    Accommodation.is_available.is_(True),
                )
                .order_by(Accommodation.price.asc(), Accommodation.accommodation_id.asc())
                .limit(1)
            )
            acc = acc_res.scalar_one_or_none()
            old_rate = (
                acc.price
                if acc is not None and acc.price > 0
                else stay.estimated_cost
            )
            _apply_stay_rate(stay, acc, target_rate, now=now)

            if summary is not None:
                updated_items = [
                    dict(item)
                    for item in summary.get("updated_items", [])
                    if isinstance(item, dict)
                ]
                updated_items.append({
                    "destination_id": stay.destination_id,
                    "name": stay.name,
                    "source": "admin_anomaly_override",
                    "old_price": str(old_rate) if old_rate is not None else None,
                    "new_price": str(target_rate.quantize(Decimal("0.01"))),
                })
                summary["updated_items"] = updated_items
                summary["stays_updated"] = int(summary.get("stays_updated") or 0) + 1

        if summary is not None:
            summary["flagged_anomalies"] = [
                row for row in flagged if row.get("destination_id") != destination_id
            ]
            policy.last_run_summary = summary

        if admin_user_id is not None:
            policy.updated_by = admin_user_id

        await self.session.commit()
        await self.session.refresh(policy)
        return self._status_payload(policy)
