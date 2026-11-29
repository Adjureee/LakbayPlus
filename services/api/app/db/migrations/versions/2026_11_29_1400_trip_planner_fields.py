"""Add trip planner activity detail fields and trip checklist column.

Revision ID: 2026_11_29_1400
Revises: 2026_11_27_0430

Additive only: adds nullable/defaulted columns on trip_itinerary_activities
(duration_minutes, category, lat, lng, why_this_fits, local_tip, is_pinned)
and nullable JSON checklist column on trips.
"""

from collections.abc import Sequence

from alembic import op
import sqlalchemy as sa


revision: str = "2026_11_29_1400"
down_revision: str | Sequence[str] | None = "2026_11_27_0430"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.add_column(
        "trips",
        sa.Column("checklist", sa.JSON(), nullable=True),
    )
    op.add_column(
        "trip_itinerary_activities",
        sa.Column("duration_minutes", sa.Integer(), nullable=True),
    )
    op.add_column(
        "trip_itinerary_activities",
        sa.Column("category", sa.String(length=50), nullable=True),
    )
    op.add_column(
        "trip_itinerary_activities",
        sa.Column("lat", sa.Float(), nullable=True),
    )
    op.add_column(
        "trip_itinerary_activities",
        sa.Column("lng", sa.Float(), nullable=True),
    )
    op.add_column(
        "trip_itinerary_activities",
        sa.Column("why_this_fits", sa.String(length=300), nullable=True),
    )
    op.add_column(
        "trip_itinerary_activities",
        sa.Column("local_tip", sa.String(length=300), nullable=True),
    )
    op.add_column(
        "trip_itinerary_activities",
        sa.Column(
            "is_pinned",
            sa.Boolean(),
            nullable=False,
            server_default=sa.text("false"),
        ),
    )


def downgrade() -> None:
    op.drop_column("trip_itinerary_activities", "is_pinned")
    op.drop_column("trip_itinerary_activities", "local_tip")
    op.drop_column("trip_itinerary_activities", "why_this_fits")
    op.drop_column("trip_itinerary_activities", "lng")
    op.drop_column("trip_itinerary_activities", "lat")
    op.drop_column("trip_itinerary_activities", "category")
    op.drop_column("trip_itinerary_activities", "duration_minutes")
    op.drop_column("trips", "checklist")
