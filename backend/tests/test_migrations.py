"""Every migration can be applied, undone and applied again."""

import psycopg
from conftest import dbmate, dsn_for, rows

MIGRATION_COUNT = 2

LEFTOVERS = """
    SELECT 'table ' || tablename FROM pg_tables
    WHERE schemaname = 'public' AND tablename <> 'schema_migrations'
    UNION ALL
    SELECT 'view ' || viewname FROM pg_views WHERE schemaname = 'public'
    UNION ALL
    SELECT 'type ' || t.typname FROM pg_type t
    JOIN pg_namespace n ON n.oid = t.typnamespace
    WHERE n.nspname = 'public' AND t.typtype = 'e'
    UNION ALL
    SELECT 'function ' || p.proname FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    LEFT JOIN pg_depend d ON d.objid = p.oid AND d.deptype = 'e'
    WHERE n.nspname = 'public' AND d.objid IS NULL
"""


def test_up_down_up(empty_database):
    dbmate(empty_database, "up")
    for _ in range(MIGRATION_COUNT):
        dbmate(empty_database, "rollback")

    with psycopg.connect(dsn_for(empty_database)) as conn:
        assert rows(conn, LEFTOVERS) == [], "a down migration left something behind"

    dbmate(empty_database, "up")
    with psycopg.connect(dsn_for(empty_database)) as conn:
        applied = rows(conn, "SELECT count(*) FROM schema_migrations")
    assert applied == [(MIGRATION_COUNT,)]
