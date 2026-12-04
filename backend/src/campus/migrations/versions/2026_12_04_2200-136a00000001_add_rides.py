"""Add rides with shared event signup and attendance."""

import sqlalchemy as sa
from alembic import op

revision = "136a00000001"
down_revision = "133a00000001"
branch_labels = None
depends_on = None


def _listing_constraints(kinds: str) -> None:
    op.drop_constraint(op.f("ck_listing_event_details"), "listing", type_="check")
    op.drop_constraint(
        op.f("ck_listing_event_attendance_mode"), "listing", type_="check"
    )
    op.create_check_constraint(
        op.f("ck_listing_event_details"),
        "listing",
        f"kind NOT IN ({kinds}) OR (event_starts_at IS NOT NULL AND "
        "event_ends_at IS NOT NULL AND event_ends_at > event_starts_at "
        "AND event_location IS NOT NULL "
        "AND event_capacity IS NOT NULL AND event_capacity > 0)",
    )
    op.create_check_constraint(
        op.f("ck_listing_event_attendance_mode"),
        "listing",
        f"(kind IN ({kinds}) AND event_attendance_mode IN ('self', 'scan')) OR "
        f"(kind NOT IN ({kinds}) AND event_attendance_mode IS NULL)",
    )


def _chat_constraints(kinds: str) -> None:
    for name in ("ck_chat_kind", "ck_chat_members_by_kind", "ck_chat_group_listing"):
        op.drop_constraint(op.f(name), "chat", type_="check")
    op.create_check_constraint(
        op.f("ck_chat_kind"), "chat", f"kind IN ('personal',{kinds})"
    )
    op.create_check_constraint(
        op.f("ck_chat_members_by_kind"),
        "chat",
        "(kind = 'personal' AND user_low_id IS NOT NULL "
        "AND user_high_id IS NOT NULL AND user_low_id <> user_high_id) OR "
        f"(kind IN ({kinds}) AND user_low_id IS NULL AND user_high_id IS NULL)",
    )
    op.create_check_constraint(
        op.f("ck_chat_group_listing"),
        "chat",
        f"(kind IN ({kinds}) AND listing_id IS NOT NULL "
        "AND interaction_id IS NULL) OR kind = 'personal'",
    )
    op.drop_index(op.f("uq_chat_listing_group"), table_name="chat")
    op.create_index(
        op.f("uq_chat_listing_group"),
        "chat",
        ["listing_id"],
        unique=True,
        postgresql_where=sa.text(f"kind IN ({kinds})"),
    )


def upgrade() -> None:
    op.create_table(
        "listing_ride",
        sa.Column("listing_id", sa.Uuid(), nullable=False),
        sa.Column("destination", sa.Text(), nullable=True),
        sa.ForeignKeyConstraint(
            ["listing_id"],
            ["listing.id"],
            name=op.f("fk_listing_ride_listing_id_listing"),
            ondelete="CASCADE",
        ),
        sa.PrimaryKeyConstraint("listing_id", name=op.f("pk_listing_ride")),
    )
    _listing_constraints("'event', 'ride'")
    _chat_constraints("'event','purchase','ride'")


def downgrade() -> None:
    # Keep published rides and their conversations usable in the old schema.
    op.execute("UPDATE listing SET kind = 'event' WHERE kind = 'ride'")
    op.execute("UPDATE chat SET kind = 'event' WHERE kind = 'ride'")
    _chat_constraints("'event','purchase'")
    _listing_constraints("'event'")
    op.drop_table("listing_ride")
