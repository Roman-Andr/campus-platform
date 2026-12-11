"""merge retention and polls heads

Revision ID: 297b61e02a91
Revises: 143a00000001, 107a00000001
Create Date: 2026-12-11 12:52:15.581487+00:00
"""

from collections.abc import Sequence

revision: str = "297b61e02a91"
down_revision: str | Sequence[str] | None = ("143a00000001", "107a00000001")
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    pass


def downgrade() -> None:
    pass
