"""Persist optional connection-specific LLM capabilities.

Revision ID: b24d6e8f0a13
Revises: a13c5f7b9d02
"""
from alembic import op
import sqlalchemy as sa

revision = "b24d6e8f0a13"
down_revision = "a13c5f7b9d02"
branch_labels = None
depends_on = None

_TABLES = ("api_configs", "user_llm_configs", "task_llm_configs")


def upgrade():
    for table in _TABLES:
        inspector = sa.inspect(op.get_bind())
        if inspector.has_table(table) and "capabilities" not in {c["name"] for c in inspector.get_columns(table)}:
            op.add_column(table, sa.Column("capabilities", sa.JSON(), nullable=True))


def downgrade():
    for table in reversed(_TABLES):
        inspector = sa.inspect(op.get_bind())
        if inspector.has_table(table) and "capabilities" in {c["name"] for c in inspector.get_columns(table)}:
            op.drop_column(table, "capabilities")
