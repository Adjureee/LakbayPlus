"""Add is_public column and partial index to trip_memories.

Revision ID: 2026_11_29_1900
Revises: 2026_11_29_1600

Additive only: enables privacy-first public traveler memories on destination pages.
"""

from collections.abc import Sequence

from alembic import op
import sqlalchemy as sa


revision: str = "2026_11_29_1900"
down_revision: str | Sequence[str] | None = "2026_11_29_1600"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.add_column(
        "trip_memories",
        sa.Column(
            "is_public",
            sa.Boolean(),
            nullable=False,
            server_default=sa.text("false"),
        ),
    )
    op.create_index(
        "ix_trip_memories_public_destination",
        "trip_memories",
        ["destination_id", sa.text("created_at DESC")],
        unique=False,
        postgresql_where=sa.text(
            "is_public = true AND status = 'active' AND destination_id IS NOT NULL"
        ),
    )


def downgrade() -> None:
    op.drop_index("ix_trip_memories_public_destination", table_name="trip_memories")
    op.drop_column("trip_memories", "is_public")
