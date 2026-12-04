"""Add the optional nationality code for a character."""

import sqlalchemy as sa
from alembic import op

revision = "f12b3c4d5e6a"
down_revision = "e9f8d7c6b5a4"
branch_labels = None
depends_on = None


def upgrade() -> None:
    columns = sa.inspect(op.get_bind()).get_columns("ai_characters")
    if not any(column["name"] == "nationality" for column in columns):
        op.add_column("ai_characters", sa.Column("nationality", sa.String(2), nullable=True))


def downgrade() -> None:
    op.drop_column("ai_characters", "nationality")
