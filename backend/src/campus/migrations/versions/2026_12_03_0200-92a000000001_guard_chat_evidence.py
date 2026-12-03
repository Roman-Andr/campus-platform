"""Prevent changes to captured complaint messages and photo references.

Revision ID: 92a000000001
Revises: 535a00000001
"""

from alembic import op

revision = "92a000000001"
down_revision = "535a00000001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.execute(
        """
        CREATE FUNCTION reject_chat_snapshot_update() RETURNS trigger
        LANGUAGE plpgsql AS $$
        BEGIN
            RAISE EXCEPTION 'Complaint chat evidence is immutable'
                USING ERRCODE = '55000';
        END
        $$
        """
    )
    op.execute(
        """
        CREATE TRIGGER chat_message_snapshot_immutable
        BEFORE UPDATE ON chat_message_snapshot
        FOR EACH ROW EXECUTE FUNCTION reject_chat_snapshot_update()
        """
    )
    op.execute(
        """
        CREATE TRIGGER chat_message_snapshot_photo_immutable
        BEFORE UPDATE ON chat_message_snapshot_photo
        FOR EACH ROW EXECUTE FUNCTION reject_chat_snapshot_update()
        """
    )


def downgrade() -> None:
    op.execute(
        "DROP TRIGGER chat_message_snapshot_photo_immutable"
        " ON chat_message_snapshot_photo"
    )
    op.execute("DROP TRIGGER chat_message_snapshot_immutable ON chat_message_snapshot")
    op.execute("DROP FUNCTION reject_chat_snapshot_update()")
