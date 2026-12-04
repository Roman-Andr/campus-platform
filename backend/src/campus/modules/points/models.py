"""Point accounts and their append-only ledger, measured in half-points."""

from enum import StrEnum
from uuid import UUID

from sqlalchemy import BigInteger, CheckConstraint, ForeignKey, Index, String, text
from sqlalchemy.orm import Mapped, mapped_column

from campus.core.db import Base, Entity


class OperationKind(StrEnum):
    START = "start"
    RESERVE = "reserve"
    TRANSFER = "transfer"
    RELEASE = "release"
    DELETE = "delete"
    COMPENSATION = "compensation"


class PointAccount(Base):
    __tablename__ = "point_account"
    __table_args__ = (
        CheckConstraint("reserved_units >= 0", name="reserved"),
        CheckConstraint("balance_units - reserved_units >= -6", name="available"),
    )

    user_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_user.id"), primary_key=True
    )
    balance_units: Mapped[int] = mapped_column(BigInteger)
    reserved_units: Mapped[int] = mapped_column(BigInteger)
    version: Mapped[int]


class PointOperation(Entity):
    __tablename__ = "point_operation"
    __table_args__ = (
        CheckConstraint(
            "(kind IN ('start', 'delete') AND interaction_id IS NULL "
            "AND reserved_delta = 0)"
            " OR (interaction_id IS NOT NULL AND ("
            "(kind = 'reserve' AND balance_delta = 0 AND reserved_delta > 0)"
            " OR (kind = 'release' AND balance_delta = 0 AND reserved_delta < 0)"
            " OR (kind = 'transfer' AND ("
            "(balance_delta >= reserved_delta AND balance_delta < 0)"
            " OR (balance_delta > 0 AND reserved_delta = 0)))"
            " OR (kind = 'compensation' AND balance_delta <> 0"
            " AND reserved_delta = 0)))",
            name="deltas",
        ),
        Index("ix_point_operation_user_id_id", "user_id", "id"),
        Index(
            "ix_point_operation_monthly_credits",
            "user_id",
            "created_at",
            postgresql_where=text("kind = 'transfer' AND balance_delta > 0"),
        ),
        Index(
            "uq_point_operation_compensation",
            "interaction_id",
            "user_id",
            unique=True,
            postgresql_where=text("kind = 'compensation'"),
        ),
        Index(
            "uq_point_operation_account_lifecycle",
            "user_id",
            "kind",
            unique=True,
            postgresql_where=text("interaction_id IS NULL"),
        ),
        Index(
            "uq_point_operation_reserve",
            "interaction_id",
            unique=True,
            postgresql_where=text("kind = 'reserve'"),
        ),
        Index(
            "uq_point_operation_settlement",
            "interaction_id",
            "user_id",
            unique=True,
            postgresql_where=text("kind IN ('release', 'transfer')"),
        ),
    )

    user_id: Mapped[UUID] = mapped_column(ForeignKey("point_account.user_id"))
    interaction_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("listing_interaction.id")
    )
    kind: Mapped[str] = mapped_column(String(16))
    balance_delta: Mapped[int] = mapped_column(BigInteger)
    reserved_delta: Mapped[int] = mapped_column(BigInteger)
