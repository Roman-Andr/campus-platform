"""Extend the Telegram identity with a notification chat and one-time link."""

import sqlalchemy as sa
from alembic import op

revision = "154a00000001"
down_revision = "141a00000001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    link = "identity_telegram_link"
    op.add_column(
        link,
        sa.Column(
            "mini_app_linked", sa.Boolean(), nullable=False, server_default=sa.true()
        ),
    )
    op.add_column(link, sa.Column("bot_chat_id", sa.BigInteger(), nullable=True))
    op.add_column(
        link, sa.Column("bot_linked_at", sa.DateTime(timezone=True), nullable=True)
    )
    op.add_column(link, sa.Column("bot_locale", sa.String(2), nullable=True))
    op.create_unique_constraint(
        op.f("uq_identity_telegram_link_bot_chat_id"), link, ["bot_chat_id"]
    )
    op.create_table(
        "identity_telegram_bot_challenge",
        sa.Column(
            "user_id",
            sa.Uuid(),
            sa.ForeignKey("identity_user.id", ondelete="CASCADE"),
            primary_key=True,
        ),
        sa.Column("token_hash", sa.LargeBinary(), nullable=False, unique=True),
        sa.Column("expires_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("confirmation_hash", sa.LargeBinary(), nullable=True),
        sa.Column("telegram_user_id", sa.BigInteger(), nullable=True),
        sa.Column("chat_id", sa.BigInteger(), nullable=True),
        sa.Column("locale", sa.String(2), nullable=True),
    )
    op.create_index(
        op.f("ix_identity_telegram_bot_challenge_expires_at"),
        "identity_telegram_bot_challenge",
        ["expires_at"],
    )
    op.create_table(
        "identity_telegram_bot_update",
        sa.Column("update_id", sa.BigInteger(), primary_key=True, autoincrement=False),
        sa.Column("expires_at", sa.DateTime(timezone=True), nullable=False),
    )
    op.create_index(
        op.f("ix_identity_telegram_bot_update_expires_at"),
        "identity_telegram_bot_update",
        ["expires_at"],
    )
    op.add_column(
        "notification",
        sa.Column(
            "telegram_delivered",
            sa.Boolean(),
            nullable=False,
            server_default=sa.false(),
        ),
    )


def downgrade() -> None:
    op.drop_column("notification", "telegram_delivered")
    op.drop_table("identity_telegram_bot_update")
    op.drop_table("identity_telegram_bot_challenge")
    link = "identity_telegram_link"
    # A bot-only link never authorized Mini App sign-in.
    op.execute(sa.text("DELETE FROM identity_telegram_link WHERE NOT mini_app_linked"))
    op.drop_constraint(
        op.f("uq_identity_telegram_link_bot_chat_id"), link, type_="unique"
    )
    for column in ("bot_locale", "bot_linked_at", "bot_chat_id", "mini_app_linked"):
        op.drop_column(link, column)
