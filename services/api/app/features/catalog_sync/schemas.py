from datetime import datetime
from decimal import Decimal
from typing import Any, Literal

from pydantic import BaseModel, Field


class CatalogSyncPolicyUpdate(BaseModel):
    sync_interval_days: int | None = Field(default=None, ge=1, le=365)
    serpapi_enabled: bool | None = None
    osm_enabled: bool | None = None
    max_calls_per_run: int | None = Field(default=None, ge=1, le=250)
    max_price_delta_pct: int | None = Field(default=None, ge=1, le=500)


class CatalogSyncRunRequest(BaseModel):
    dry_run: bool = False
    force: bool = False
    source: Literal["all", "serpapi", "osm"] = "all"
    max_calls: int | None = Field(default=None, ge=1, le=250)


class CatalogSyncAnomaly(BaseModel):
    destination_id: int
    name: str
    old_price: str | None = None
    new_price: str
    delta_pct: float | None = None
    reason: str


class CatalogSyncAnomalyResolveRequest(BaseModel):
    action: Literal["apply", "dismiss"] = "apply"
    override_price: Decimal | None = Field(default=None, gt=0, le=1000000)


class CatalogSyncRunResult(BaseModel):
    status: Literal["completed", "dry_run", "skipped_within_interval"]
    message: str
    started_at: datetime
    next_due_at: datetime | None = None
    serpapi_configured: bool
    serpapi_calls_made: int = 0
    osm_queries_made: int = 0
    stays_updated: int = 0
    osm_updated: int = 0
    skipped_fresh: int = 0
    low_confidence_skipped: list[dict[str, Any]] = Field(default_factory=list)
    flagged_anomalies: list[CatalogSyncAnomaly] = Field(default_factory=list)
    updated_items: list[dict[str, Any]] = Field(default_factory=list)


class CatalogSyncStatusResponse(BaseModel):
    sync_interval_days: int
    serpapi_enabled: bool
    osm_enabled: bool
    max_calls_per_run: int
    max_price_delta_pct: int
    serpapi_configured: bool
    serpapi_monthly_call_budget: int
    last_run_at: datetime | None = None
    next_due_at: datetime | None = None
    last_run_status: str | None = None
    last_run_summary: dict[str, Any] | None = None
