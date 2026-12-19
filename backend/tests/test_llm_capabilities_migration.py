"""能力列迁移真跑旧 schema，保留数据、索引和哨兵配置。"""
import importlib.util
from pathlib import Path

from alembic.migration import MigrationContext
from alembic.operations import Operations
import sqlalchemy as sa


def test_gate_capability_columns_upgrade_idempotent_and_downgrade(tmp_path):
    path = Path(__file__).parents[1] / 'alembic/versions/b24d6e8f0a13_llm_capabilities.py'
    spec = importlib.util.spec_from_file_location('capability_migration', path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    engine = sa.create_engine('sqlite:///' + (tmp_path / 'legacy.db').as_posix())
    try:
        with engine.begin() as connection:
            for table in ('api_configs', 'user_llm_configs', 'task_llm_configs'):
                connection.exec_driver_sql(f'CREATE TABLE {table} (id INTEGER PRIMARY KEY, user_id INTEGER, model TEXT)')
                connection.exec_driver_sql(f'CREATE INDEX ix_{table}_owner ON {table}(user_id)')
                connection.exec_driver_sql(f"INSERT INTO {table} VALUES (1, 0, 'opaque')")
            module.op = Operations(MigrationContext.configure(connection))
            module.upgrade()
            module.upgrade()
            for table in module._TABLES:
                assert connection.exec_driver_sql(f'SELECT model, capabilities FROM {table}').one() == ('opaque', None)
                assert sa.inspect(connection).get_indexes(table)[0]['name'] == f'ix_{table}_owner'
            module.downgrade()
            for table in module._TABLES:
                assert 'capabilities' not in {c['name'] for c in sa.inspect(connection).get_columns(table)}
                assert connection.exec_driver_sql(f'SELECT model FROM {table}').scalar_one() == 'opaque'
    finally:
        engine.dispose()
