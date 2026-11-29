"""Add is_featured and featured_rank columns to destinations table.

Revision ID: 2026_11_29_1600
Revises: 2026_11_29_1400

Additive only: enables Admin curation of Top Davao Picks without hardcoded IDs.
"""

from collections.abc import Sequence

from alembic import op
import sqlalchemy as sa


revision: str = "2026_11_29_1600"
down_revision: str | Sequence[str] | None = "2026_11_29_1400"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.add_column(
        "destinations",
        sa.Column(
            "is_featured",
            sa.Boolean(),
            nullable=False,
            server_default=sa.text("false"),
        ),
    )
    op.add_column(
        "destinations",
        sa.Column("featured_rank", sa.Integer(), nullable=True),
    )
    op.create_index(
        op.f("ix_destinations_is_featured"),
        "destinations",
        ["is_featured"],
        unique=False,
    )


def downgrade() -> None:
    op.drop_index(op.f("ix_destinations_is_featured"), table_name="destinations")
    op.drop_column("destinations", "featured_rank")
    op.drop_column("destinations", "is_featured")
