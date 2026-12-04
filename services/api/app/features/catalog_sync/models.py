from datetime import datetime
from typing import Any

from sqlalchemy import Boolean, CheckConstraint, DateTime, ForeignKey, Integer, JSON, String, func
from sqlalchemy.orm import Mapped, mapped_column

from app.db.base import Base


class CatalogSyncPolicy(Base):
    """Singleton policy governing $0 monthly price & hours sync cadence."""

    __tablename__ = "catalog_sync_policy"
    __table_args__ = (
        CheckConstraint(
            "sync_interval_days >= 1 AND sync_interval_days <= 365",
            name="ck_catalog_sync_policy_interval_range",
        ),
        CheckConstraint(
            "max_calls_per_run >= 1 AND max_calls_per_run <= 250",
            name="ck_catalog_sync_policy_max_calls_range",
        ),
        CheckConstraint(
            "max_price_delta_pct >= 1 AND max_price_delta_pct <= 500",
            name="ck_catalog_sync_policy_delta_range",
        ),
    )

    policy_id: Mapped[int] = mapped_column(Integer, primary_key=True, default=1)
    sync_interval_days: Mapped[int] = mapped_column(
        Integer, nullable=False, default=30, server_default="30",
    )
    serpapi_enabled: Mapped[bool] = mapped_column(
        Boolean, nullable=False, default=True, server_default="true",
    )
    osm_enabled: Mapped[bool] = mapped_column(
        Boolean, nullable=False, default=True, server_default="true",
    )
    max_calls_per_run: Mapped[int] = mapped_column(
        Integer, nullable=False, default=45, server_default="45",
    )
    max_price_delta_pct: Mapped[int] = mapped_column(
        Integer, nullable=False, default=50, server_default="50",
    )
    last_run_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    last_run_status: Mapped[str | None] = mapped_column(String(40))
    last_run_summary: Mapped[dict[str, Any] | None] = mapped_column(JSON)
    updated_by: Mapped[int | None] = mapped_column(
        ForeignKey("users.user_id", ondelete="SET NULL"),
    )
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        server_default=func.now(),
        onupdate=func.now(),
    )
