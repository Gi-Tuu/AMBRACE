"""Store the character owner's opt-in for new setting suggestions."""

import sqlalchemy as sa
from alembic import op

revision = "a13c5f7b9d02"
down_revision = "f12b3c4d5e6a"
branch_labels = None
depends_on = None


def upgrade() -> None:
    # A fresh create_all database can already have the current ORM column.
    if not any(c["name"] == "setting_suggestions_enabled"
               for c in sa.inspect(op.get_bind()).get_columns("ai_characters")):
        op.add_column("ai_characters", sa.Column(
            "setting_suggestions_enabled", sa.Boolean(), nullable=False, server_default=sa.false(),
        ))


def downgrade() -> None:
    op.drop_column("ai_characters", "setting_suggestions_enabled")
