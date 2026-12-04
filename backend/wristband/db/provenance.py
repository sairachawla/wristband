"""Write catalog values together with where they came from.

Every value an outside source gives us has a `field_source` row naming
that source. The kill switch reads those rows, so a value written
without one can never be removed. Nothing else in the backend should
INSERT into or UPDATE a catalog table directly: go through
`create_sourced` and `write_sourced`.

When two sources disagree about a field, the one earlier in
`SOURCE_ORDER` wins. A fetch can never overwrite what a person typed.
"""

from dataclasses import dataclass, field
from typing import Any, Literal
from uuid import UUID

import psycopg
from psycopg import sql

Kind = Literal["artist", "venue", "tour", "show"]
Source = Literal["user", "musicbrainz", "ticketmaster", "setlistfm", "internal"]

# Most trusted first. "internal" is a value we derived ourselves, such as
# a fallback tour name, so any real source may replace it.
SOURCE_ORDER: tuple[Source, ...] = (
    "user",
    "musicbrainz",
    "ticketmaster",
    "setlistfm",
    "internal",
)

# The columns a source may set, per kind. Table and column names are put
# into SQL text, so only names listed here are ever accepted.
SOURCED_COLUMNS: dict[Kind, frozenset[str]] = {
    "artist": frozenset({"name", "sort_name", "disambiguation"}),
    "venue": frozenset(
        {"lat", "lng", "geohash", "address", "city", "region", "country", "timezone"}
    ),
    "tour": frozenset({"artist_id", "name", "kind", "start_date", "end_date"}),
    "show": frozenset(
        {
            "venue_id",
            "room_id",
            "tour_id",
            "tour_leg_id",
            "local_date",
            "doors_at",
            "day_sequence",
            "status",
        }
    ),
}


@dataclass
class WriteResult:
    """What `write_sourced` did with each field it was given."""

    written: list[str] = field(default_factory=list)
    # field name -> the more trusted source whose value was left in place
    kept: dict[str, Source] = field(default_factory=dict)


def outranks(a: Source, b: Source) -> bool:
    """True when `a` is trusted at least as much as `b`.

    A source may always replace its own earlier value.
    """
    return SOURCE_ORDER.index(a) <= SOURCE_ORDER.index(b)


def _check(kind: Kind, fields: dict[str, Any], source: Source) -> None:
    if kind not in SOURCED_COLUMNS:
        raise ValueError(f"unknown kind: {kind!r}")
    if source not in SOURCE_ORDER:
        raise ValueError(f"unknown source: {source!r}")
    if not fields:
        raise ValueError("no fields given")
    unknown = sorted(set(fields) - SOURCED_COLUMNS[kind])
    if unknown:
        raise ValueError(f"{kind} has no sourced column named {', '.join(unknown)}")


def _record_sources(
    conn: psycopg.Connection, kind: Kind, entity_id: UUID, names: list[str], source: Source
) -> None:
    conn.cursor().executemany(
        """
        INSERT INTO field_source (kind, entity_id, field, source)
        VALUES (%s, %s, %s, %s)
        ON CONFLICT (kind, entity_id, field)
        DO UPDATE SET source = EXCLUDED.source, set_at = now()
        """,
        [(kind, entity_id, name, source) for name in names],
    )


def create_sourced(
    conn: psycopg.Connection,
    kind: Kind,
    fields: dict[str, Any],
    source: Source,
    source_id: str | None = None,
) -> UUID:
    """Insert a new catalog row and record `source` for every field given.

    `source_id` is the row's id in the outside system. Pass it for an
    outside source so the row can be found again on the next fetch.
    Returns the new row's id. Nothing is written if any part fails.
    """
    _check(kind, fields, source)
    names = list(fields)
    insert = sql.SQL("INSERT INTO {} ({}) VALUES ({}) RETURNING id").format(
        sql.Identifier(kind),
        sql.SQL(", ").join(map(sql.Identifier, names)),
        sql.SQL(", ").join(sql.Placeholder() * len(names)),
    )
    with conn.transaction():
        entity_id = conn.execute(insert, [fields[n] for n in names]).fetchone()[0]
        _record_sources(conn, kind, entity_id, names, source)
        if source_id is not None:
            link_external(conn, kind, entity_id, source, source_id)
    return entity_id


def write_sourced(
    conn: psycopg.Connection,
    kind: Kind,
    entity_id: UUID | str,
    fields: dict[str, Any],
    source: Source,
) -> WriteResult:
    """Set fields on an existing row, where `source` is allowed to.

    A field is written when nothing has set it yet or when `source`
    outranks whoever did. Otherwise the existing value stays, and the
    field is reported in `WriteResult.kept`. Nothing is written if any
    part fails. Raises LookupError if the row does not exist.
    """
    _check(kind, fields, source)
    result = WriteResult()
    with conn.transaction():
        # Lock the row so two writers cannot both read the old sources.
        locked = conn.execute(
            sql.SQL("SELECT 1 FROM {} WHERE id = %s FOR UPDATE").format(sql.Identifier(kind)),
            (entity_id,),
        ).fetchone()
        if locked is None:
            raise LookupError(f"no {kind} with id {entity_id}")

        current: dict[str, Source] = dict(
            conn.execute(
                "SELECT field, source::text FROM field_source WHERE kind = %s AND entity_id = %s",
                (kind, entity_id),
            ).fetchall()
        )
        for name in fields:
            holder = current.get(name)
            if holder is None or outranks(source, holder):
                result.written.append(name)
            else:
                result.kept[name] = holder

        if result.written:
            update = sql.SQL("UPDATE {} SET {} WHERE id = %s").format(
                sql.Identifier(kind),
                sql.SQL(", ").join(
                    sql.SQL("{} = %s").format(sql.Identifier(n)) for n in result.written
                ),
            )
            conn.execute(update, [fields[n] for n in result.written] + [entity_id])
            _record_sources(conn, kind, entity_id, result.written, source)
    return result


def link_external(
    conn: psycopg.Connection,
    kind: Kind,
    entity_id: UUID | str,
    source: Source,
    source_id: str,
    source_url: str | None = None,
) -> None:
    """Record that an outside source knows this row under `source_id`."""
    conn.execute(
        """
        INSERT INTO external_ref (kind, entity_id, source, source_id, source_url)
        VALUES (%s, %s, %s, %s, %s)
        ON CONFLICT (source, kind, source_id)
        DO UPDATE SET entity_id = EXCLUDED.entity_id,
                      source_url = EXCLUDED.source_url,
                      fetched_at = now()
        """,
        (kind, entity_id, source, source_id, source_url),
    )


def find_by_external(
    conn: psycopg.Connection, kind: Kind, source: Source, source_id: str
) -> UUID | None:
    """The row an outside source knows under `source_id`, if we have it."""
    row = conn.execute(
        "SELECT entity_id FROM external_ref WHERE kind = %s AND source = %s AND source_id = %s",
        (kind, source, source_id),
    ).fetchone()
    return row[0] if row else None
