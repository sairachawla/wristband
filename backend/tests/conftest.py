"""Disposable databases for the tests.

The migrations are applied with dbmate, the same tool that applies them
everywhere else, into a template database that also gets the fixture.
Each test then gets its own copy of the template, so a test may destroy
its database freely and the next one still starts clean.
"""

import os
import pathlib
import subprocess
import uuid

import psycopg
import pytest

REPO = pathlib.Path(__file__).resolve().parents[2]
MIGRATIONS = REPO / "db" / "migrations"
FIXTURE = pathlib.Path(__file__).parent / "fixtures" / "catalog.sql"
ADMIN_DSN = os.environ.get("WRISTBAND_ADMIN_DSN", "postgresql://localhost:5432/postgres")


def dsn_for(database: str) -> str:
    return ADMIN_DSN.rsplit("/", 1)[0] + "/" + database


def dbmate(database: str, *command: str) -> None:
    subprocess.run(
        [
            "dbmate",
            "--url",
            dsn_for(database) + "?sslmode=disable",
            "--migrations-dir",
            str(MIGRATIONS),
            "--no-dump-schema",
            *command,
        ],
        check=True,
        capture_output=True,
        text=True,
    )


def _create(database: str, template: str | None = None) -> None:
    clause = f' TEMPLATE "{template}"' if template else ""
    with psycopg.connect(ADMIN_DSN, autocommit=True) as admin:
        admin.execute(f'CREATE DATABASE "{database}"{clause}')


def _drop(database: str) -> None:
    with psycopg.connect(ADMIN_DSN, autocommit=True) as admin:
        admin.execute(f'DROP DATABASE IF EXISTS "{database}" WITH (FORCE)')


@pytest.fixture(scope="session")
def template():
    name = f"wristband_tpl_{uuid.uuid4().hex[:10]}"
    _create(name)
    try:
        dbmate(name, "up")
        with psycopg.connect(dsn_for(name), autocommit=True) as conn:
            conn.execute(FIXTURE.read_text())
        yield name
    finally:
        _drop(name)


@pytest.fixture()
def db(template):
    """A connection to a private copy of the fixture database."""
    name = f"wristband_test_{uuid.uuid4().hex[:10]}"
    _create(name, template)
    try:
        with psycopg.connect(dsn_for(name), autocommit=True) as conn:
            yield conn
    finally:
        _drop(name)


@pytest.fixture()
def empty_database():
    """The name of a database with nothing in it, not even the schema."""
    name = f"wristband_empty_{uuid.uuid4().hex[:10]}"
    _create(name)
    try:
        yield name
    finally:
        _drop(name)


def one(conn, sql, *args):
    """The single value a query returns."""
    return conn.execute(sql, args).fetchone()[0]


def rows(conn, sql, *args):
    return conn.execute(sql, args).fetchall()


def uid(prefix: str, n: int) -> str:
    """Fixture ids: uid('d', 4) is show d4."""
    return f"{prefix}0000000-0000-4000-8000-{n:012d}"
