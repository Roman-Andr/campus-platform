"""Keep the old dialogue as default and scope future turns by conversation."""

import sqlalchemy as sa
from alembic import op

revision = "790a00000001"
down_revision = "772a00000001"
branch_labels = None
depends_on = None

TURN = "ai_assistant_turn"
CONVERSATION = "ai_assistant_conversation"
OWNER_FK = "fk_ai_assistant_turn_conversation_owner"
LEGACY_KEY = "uq_ai_assistant_turn_user_id_request_key"
THREAD_KEY = "uq_ai_assistant_turn_conversation_id_request_key"
LEGACY_INDEX = "ix_ai_assistant_turn_user_id_created_at_id"
THREAD_INDEX = "ix_ai_assistant_turn_conversation_created_id"


def upgrade() -> None:
    op.create_table(
        CONVERSATION,
        sa.Column("id", sa.Uuid(), server_default=sa.text("uuidv7()"), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("user_id", sa.Uuid(), nullable=False),
        sa.Column("title", sa.String(120)),
        sa.Column("is_default", sa.Boolean(), nullable=False),
        sa.Column("create_key", sa.Uuid()),
        sa.Column("deleted_at", sa.DateTime(timezone=True)),
        sa.CheckConstraint(
            "deleted_at IS NULL OR "
            "(NOT is_default AND title IS NULL AND create_key IS NOT NULL)",
            name="empty_tombstone",
        ),
        sa.PrimaryKeyConstraint("id"),
        sa.ForeignKeyConstraint(["user_id"], ["identity_user.id"], ondelete="CASCADE"),
        sa.UniqueConstraint("id", "user_id"),
        sa.UniqueConstraint("user_id", "create_key"),
    )
    op.create_index(
        "uq_ai_assistant_conversation_default",
        CONVERSATION,
        ["user_id"],
        unique=True,
        postgresql_where=sa.text("is_default"),
    )
    op.create_index(
        "ix_ai_assistant_conversation_user_created_id",
        CONVERSATION,
        ["user_id", "created_at", "id"],
    )
    op.add_column(TURN, sa.Column("conversation_id", sa.Uuid()))
    op.execute(
        """
        INSERT INTO ai_assistant_conversation
                    (user_id, created_at, updated_at, is_default)
        SELECT user_id, min(created_at), max(updated_at), true
        FROM ai_assistant_turn
        GROUP BY user_id
        """
    )
    op.execute(
        """
        UPDATE ai_assistant_turn AS turn SET conversation_id = conversation.id
        FROM ai_assistant_conversation AS conversation
        WHERE conversation.user_id = turn.user_id AND conversation.is_default
        """
    )
    op.alter_column(TURN, "conversation_id", nullable=False)
    op.create_foreign_key(
        OWNER_FK,
        TURN,
        CONVERSATION,
        ["conversation_id", "user_id"],
        ["id", "user_id"],
        ondelete="CASCADE",
    )
    op.drop_constraint(LEGACY_KEY, TURN, type_="unique")
    op.create_unique_constraint(THREAD_KEY, TURN, ["conversation_id", "request_key"])
    op.drop_index(LEGACY_INDEX, table_name=TURN)
    op.create_index(THREAD_INDEX, TURN, ["conversation_id", "created_at", "id"])


def downgrade() -> None:
    # Never silently expose previously separate conversations in the old
    # single-dialogue API or destroy the owner's new data during rollback.
    op.execute(
        """
        DO $$
        BEGIN
            IF EXISTS (
                SELECT 1 FROM ai_assistant_conversation
                WHERE NOT is_default AND deleted_at IS NULL
            ) THEN
                RAISE EXCEPTION 'Cannot downgrade with extra assistant conversations';
            END IF;
        END
        $$;
        """
    )
    op.drop_index(THREAD_INDEX, table_name=TURN)
    op.create_index(LEGACY_INDEX, TURN, ["user_id", "created_at", "id"])
    op.drop_constraint(THREAD_KEY, TURN, type_="unique")
    op.create_unique_constraint(LEGACY_KEY, TURN, ["user_id", "request_key"])
    op.drop_constraint(OWNER_FK, TURN, type_="foreignkey")
    op.drop_column(TURN, "conversation_id")
    op.drop_table(CONVERSATION)
