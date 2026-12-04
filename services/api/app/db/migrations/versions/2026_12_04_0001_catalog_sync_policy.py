"""Create catalog_sync_policy table for Admin monthly price sync intervals.

Revision ID: 2026_12_04_0001
Revises: 2026_11_29_1900
"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op


revision: str = "2026_12_04_0001"
down_revision: str | Sequence[str] | None = "2026_11_29_1900"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.create_table(
        "catalog_sync_policy",
        sa.Column("policy_id", sa.Integer(), nullable=False),
        sa.Column(
            "sync_interval_days",
            sa.Integer(),
            nullable=False,
            server_default=sa.text("30"),
        ),
        sa.Column(
            "serpapi_enabled",
            sa.Boolean(),
            nullable=False,
            server_default=sa.text("true"),
        ),
        sa.Column(
            "osm_enabled",
            sa.Boolean(),
            nullable=False,
            server_default=sa.text("true"),
        ),
        sa.Column(
            "max_calls_per_run",
            sa.Integer(),
            nullable=False,
            server_default=sa.text("45"),
        ),
        sa.Column(
            "max_price_delta_pct",
            sa.Integer(),
            nullable=False,
            server_default=sa.text("50"),
        ),
        sa.Column("last_run_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("last_run_status", sa.String(length=40), nullable=True),
        sa.Column("last_run_summary", sa.JSON(), nullable=True),
        sa.Column(
            "updated_by",
            sa.Integer(),
            sa.ForeignKey("users.user_id", ondelete="SET NULL"),
            nullable=True,
        ),
        sa.Column(
            "updated_at",
            sa.DateTime(timezone=True),
            server_default=sa.text("now()"),
            nullable=False,
        ),
        sa.PrimaryKeyConstraint("policy_id", name=op.f("pk_catalog_sync_policy")),
        sa.CheckConstraint(
            "sync_interval_days >= 1 AND sync_interval_days <= 365",
            name="ck_catalog_sync_policy_interval_range",
        ),
        sa.CheckConstraint(
            "max_calls_per_run >= 1 AND max_calls_per_run <= 250",
            name="ck_catalog_sync_policy_max_calls_range",
        ),
        sa.CheckConstraint(
            "max_price_delta_pct >= 1 AND max_price_delta_pct <= 500",
            name="ck_catalog_sync_policy_delta_range",
        ),
    )
    op.execute(
        sa.text(
            "INSERT INTO catalog_sync_policy (policy_id, sync_interval_days, serpapi_enabled, osm_enabled, max_calls_per_run, max_price_delta_pct) "
            "VALUES (1, 30, true, true, 45, 50)"
        )
    )


def downgrade() -> None:
    op.drop_table("catalog_sync_policy")
