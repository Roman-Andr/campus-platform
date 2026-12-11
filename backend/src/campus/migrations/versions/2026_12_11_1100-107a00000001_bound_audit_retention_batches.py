"""Bound privileged audit retention without granting UPDATE or DELETE to callers.

Revision ID: 107a00000001
Revises: 151a00000001
"""

from collections.abc import Sequence

from alembic import op

revision: str = "107a00000001"
down_revision: str | Sequence[str] | None = "151a00000001"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None

ROLE = "campus_audit_retention"


def upgrade() -> None:
    op.execute("DROP FUNCTION audit_purge_expired(interval)")
    op.execute(
        """
        CREATE FUNCTION audit_purge_expired(
            retention interval, batch_size integer, as_of timestamptz
        ) RETURNS bigint
        LANGUAGE plpgsql SECURITY DEFINER
        SET search_path = pg_catalog, pg_temp AS $$
        DECLARE
            deleted bigint;
        BEGIN
            IF retention IS NULL OR retention < interval '1096 days' THEN
                RAISE EXCEPTION 'audit retention must be at least 1096 days'
                    USING ERRCODE = 'invalid_parameter_value';
            END IF;
            IF batch_size IS NULL OR batch_size < 1 OR batch_size > 10000
                OR as_of IS NULL THEN
                RAISE EXCEPTION 'audit purge requires a time and batch of 1..10000'
                    USING ERRCODE = 'invalid_parameter_value';
            END IF;
            -- DELETE is exclusive to this function; row locks require UPDATE.
            IF NOT pg_try_advisory_xact_lock(
                hashtextextended('audit-retention', 0)
            ) THEN
                RETURN 0;
            END IF;
            DELETE FROM public.audit_record
            WHERE id IN (
                SELECT id FROM public.audit_record
                WHERE occurred_at < LEAST(as_of, statement_timestamp()) - retention
                ORDER BY occurred_at, id
                LIMIT batch_size
            );
            GET DIAGNOSTICS deleted = ROW_COUNT;
            RETURN deleted;
        END
        $$
        """
    )
    op.execute(
        "ALTER FUNCTION audit_purge_expired(interval, integer, timestamptz)"
        f" OWNER TO {ROLE}"
    )
    op.execute(
        "REVOKE ALL ON FUNCTION"
        " audit_purge_expired(interval, integer, timestamptz) FROM PUBLIC"
    )
    op.execute(
        "GRANT EXECUTE ON FUNCTION"
        " audit_purge_expired(interval, integer, timestamptz) TO CURRENT_USER"
    )


def downgrade() -> None:
    op.execute("DROP FUNCTION audit_purge_expired(interval, integer, timestamptz)")
    op.execute(
        """
        CREATE FUNCTION audit_purge_expired(retention interval) RETURNS bigint
        LANGUAGE plpgsql SECURITY DEFINER
        SET search_path = pg_catalog, pg_temp AS $$
        DECLARE
            deleted bigint;
        BEGIN
            IF retention IS NULL OR retention < interval '1096 days' THEN
                RAISE EXCEPTION 'audit retention must be at least 1096 days'
                    USING ERRCODE = 'invalid_parameter_value';
            END IF;
            DELETE FROM public.audit_record
            WHERE occurred_at < statement_timestamp() - retention;
            GET DIAGNOSTICS deleted = ROW_COUNT;
            RETURN deleted;
        END
        $$
        """
    )
    op.execute(f"ALTER FUNCTION audit_purge_expired(interval) OWNER TO {ROLE}")
    op.execute("REVOKE ALL ON FUNCTION audit_purge_expired(interval) FROM PUBLIC")
    op.execute(
        "GRANT EXECUTE ON FUNCTION audit_purge_expired(interval) TO CURRENT_USER"
    )
