"""Create friendships table, user headline/location columns, AI run result_payload, and extended notification types.

Revision ID: 2026_12_05_0001
Revises: 2026_12_04_0001
"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op


revision: str = "2026_12_05_0001"
down_revision: str | Sequence[str] | None = "2026_12_04_0001"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None

OLD_EVENTS = (
    "'trip_member_added', 'trip_invitation', 'trip_invitation_accepted', "
    "'trip_invitation_declined', 'task_assigned', 'task_updated', "
    "'expense_created', 'expense_updated', 'expense_voided', "
    "'trip_updated', 'trip_route_updated'"
)
NEW_EVENTS = (
    OLD_EVENTS
    + ", 'friend_request', 'friend_request_accepted', 'ai_itinerary_ready', 'ai_chat_ready'"
)

OLD_ENTITIES = "'trip', 'trip_member', 'trip_task', 'trip_expense', 'trip_route'"
NEW_ENTITIES = OLD_ENTITIES + ", 'friendship', 'ai_run'"


def upgrade() -> None:
    op.add_column("users", sa.Column("headline", sa.String(length=160), nullable=True))
    op.add_column("users", sa.Column("location", sa.String(length=160), nullable=True))
    op.add_column("ai_generation_runs", sa.Column("result_payload", sa.JSON(), nullable=True))

    op.create_table(
        "friendships",
        sa.Column("friendship_id", sa.Integer(), nullable=False),
        sa.Column(
            "user_low_id",
            sa.Integer(),
            sa.ForeignKey("users.user_id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column(
            "user_high_id",
            sa.Integer(),
            sa.ForeignKey("users.user_id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column(
            "requester_user_id",
            sa.Integer(),
            sa.ForeignKey("users.user_id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column(
            "addressee_user_id",
            sa.Integer(),
            sa.ForeignKey("users.user_id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column("status", sa.String(length=30), nullable=False, server_default=sa.text("'pending'")),
        sa.Column("responded_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column(
            "created_at",
            sa.DateTime(timezone=True),
            server_default=sa.text("now()"),
            nullable=False,
        ),
        sa.Column(
            "updated_at",
            sa.DateTime(timezone=True),
            server_default=sa.text("now()"),
            nullable=False,
        ),
        sa.PrimaryKeyConstraint("friendship_id", name=op.f("pk_friendships")),
        sa.UniqueConstraint("user_low_id", "user_high_id", name="uq_friendships_pair"),
        sa.CheckConstraint("user_low_id < user_high_id", name="ck_friendships_ordered_pair"),
        sa.CheckConstraint(
            "requester_user_id != addressee_user_id",
            name="ck_friendships_not_self",
        ),
        sa.CheckConstraint(
            "status IN ('pending', 'accepted', 'declined')",
            name="ck_friendships_status",
        ),
    )
    op.create_index(op.f("ix_friendships_friendship_id"), "friendships", ["friendship_id"])
    op.create_index(op.f("ix_friendships_user_low_id"), "friendships", ["user_low_id"])
    op.create_index(op.f("ix_friendships_user_high_id"), "friendships", ["user_high_id"])
    op.create_index(op.f("ix_friendships_requester_user_id"), "friendships", ["requester_user_id"])
    op.create_index(op.f("ix_friendships_addressee_user_id"), "friendships", ["addressee_user_id"])
    op.create_index(op.f("ix_friendships_status"), "friendships", ["status"])
    op.create_index(
        "ix_friendships_addressee_status",
        "friendships",
        ["addressee_user_id", "status"],
    )
    op.create_index(
        "ix_friendships_requester_status",
        "friendships",
        ["requester_user_id", "status"],
    )

    op.drop_constraint("ck_notifications_event_type", "notifications", type_="check")
    op.create_check_constraint(
        "ck_notifications_event_type",
        "notifications",
        f"event_type IN ({NEW_EVENTS})",
    )
    op.drop_constraint("ck_notifications_entity_type", "notifications", type_="check")
    op.create_check_constraint(
        "ck_notifications_entity_type",
        "notifications",
        f"entity_type IS NULL OR entity_type IN ({NEW_ENTITIES})",
    )


def downgrade() -> None:
    op.execute(
        "DELETE FROM notifications WHERE event_type IN "
        "('friend_request', 'friend_request_accepted', 'ai_itinerary_ready', 'ai_chat_ready') "
        "OR entity_type IN ('friendship', 'ai_run')"
    )
    op.drop_constraint("ck_notifications_entity_type", "notifications", type_="check")
    op.create_check_constraint(
        "ck_notifications_entity_type",
        "notifications",
        f"entity_type IS NULL OR entity_type IN ({OLD_ENTITIES})",
    )
    op.drop_constraint("ck_notifications_event_type", "notifications", type_="check")
    op.create_check_constraint(
        "ck_notifications_event_type",
        "notifications",
        f"event_type IN ({OLD_EVENTS})",
    )

    op.drop_index("ix_friendships_requester_status", table_name="friendships")
    op.drop_index("ix_friendships_addressee_status", table_name="friendships")
    op.drop_index(op.f("ix_friendships_status"), table_name="friendships")
    op.drop_index(op.f("ix_friendships_addressee_user_id"), table_name="friendships")
    op.drop_index(op.f("ix_friendships_requester_user_id"), table_name="friendships")
    op.drop_index(op.f("ix_friendships_user_high_id"), table_name="friendships")
    op.drop_index(op.f("ix_friendships_user_low_id"), table_name="friendships")
    op.drop_index(op.f("ix_friendships_friendship_id"), table_name="friendships")
    op.drop_table("friendships")

    op.drop_column("ai_generation_runs", "result_payload")
    op.drop_column("users", "location")
    op.drop_column("users", "headline")
