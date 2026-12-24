"""Remember the configured password hash of the first administrator.

Revision ID: 0040
Revises: 0039
"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op

revision: str = "0040"
down_revision: str | None = "0039"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    """Add ``users.config_password_hash``."""
    op.add_column("users", sa.Column("config_password_hash", sa.String(255), nullable=True))


def downgrade() -> None:
    """Drop ``users.config_password_hash``."""
    op.drop_column("users", "config_password_hash")
