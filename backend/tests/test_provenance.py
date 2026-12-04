"""Catalog values are written together with where they came from."""

import psycopg
import pytest
from conftest import one, rows, uid

from wristband.db import provenance
from wristband.db.provenance import (
    create_sourced,
    find_by_external,
    outranks,
    write_sourced,
)

FONTAINES = uid("a", 1)
ROMANCE = uid("c", 1)  # name from setlistfm, dates from ticketmaster
HELLFIRE = uid("c", 2)  # name typed by a user


def sources(db, kind, entity_id):
    return dict(
        rows(
            db,
            "SELECT field, source::text FROM field_source WHERE kind = %s AND entity_id = %s",
            kind,
            entity_id,
        )
    )


# -- creating ---------------------------------------------------------


def test_creating_a_row_records_a_source_for_every_field(db):
    tour = create_sourced(
        db,
        "tour",
        {"artist_id": FONTAINES, "name": "Skinty Fia Tour", "start_date": "2022-04-20"},
        "setlistfm",
        source_id="slfm-tour-skinty",
    )
    assert one(db, "SELECT name FROM tour WHERE id = %s", tour) == "Skinty Fia Tour"
    assert sources(db, "tour", tour) == {
        "artist_id": "setlistfm",
        "name": "setlistfm",
        "start_date": "setlistfm",
    }
    assert find_by_external(db, "tour", "setlistfm", "slfm-tour-skinty") == tour


def test_a_row_we_do_not_have_is_not_found(db):
    assert find_by_external(db, "tour", "setlistfm", "never-seen") is None


def test_a_failed_create_leaves_nothing_behind(db):
    before = one(db, "SELECT count(*) FROM field_source")
    with pytest.raises(psycopg.errors.CheckViolation):
        # a tour that is not a festival needs an artist
        create_sourced(db, "tour", {"name": "Orphan Tour"}, "setlistfm")
    assert one(db, "SELECT count(*) FROM tour WHERE name = 'Orphan Tour'") == 0
    assert one(db, "SELECT count(*) FROM field_source") == before


# -- who wins ---------------------------------------------------------


def test_the_order_of_trust(db):
    assert outranks("user", "musicbrainz")
    assert outranks("musicbrainz", "ticketmaster")
    assert outranks("ticketmaster", "setlistfm")
    assert outranks("setlistfm", "internal")
    assert outranks("setlistfm", "setlistfm")
    assert not outranks("setlistfm", "user")


def test_a_more_trusted_source_overwrites_and_takes_the_field(db):
    result = write_sourced(db, "tour", ROMANCE, {"name": "Romance World Tour"}, "ticketmaster")
    assert result.written == ["name"]
    assert one(db, "SELECT name FROM tour WHERE id = %s", ROMANCE) == "Romance World Tour"
    assert sources(db, "tour", ROMANCE)["name"] == "ticketmaster"


def test_a_fetch_cannot_overwrite_what_a_person_typed(db):
    result = write_sourced(db, "tour", HELLFIRE, {"name": "Hellfire World Tour"}, "setlistfm")
    assert result.written == []
    assert result.kept == {"name": "user"}
    assert one(db, "SELECT name FROM tour WHERE id = %s", HELLFIRE) == "Hellfire Tour"
    assert sources(db, "tour", HELLFIRE)["name"] == "user"


def test_each_field_is_decided_on_its_own(db):
    """setlist.fm holds the name but not the dates, so it may change only the name."""
    result = write_sourced(
        db, "tour", ROMANCE, {"name": "Romance", "start_date": "2025-01-01"}, "setlistfm"
    )
    assert result.written == ["name"]
    assert result.kept == {"start_date": "ticketmaster"}
    assert rows(db, "SELECT name, start_date::text FROM tour WHERE id = %s", ROMANCE) == [
        ("Romance", "2025-04-11")
    ]


def test_a_field_nobody_has_set_can_be_set_by_anyone(db):
    result = write_sourced(db, "tour", HELLFIRE, {"end_date": "2022-12-01"}, "setlistfm")
    assert result.written == ["end_date"]
    assert sources(db, "tour", HELLFIRE)["end_date"] == "setlistfm"


def test_a_person_can_always_correct_a_value(db):
    write_sourced(db, "tour", ROMANCE, {"start_date": "2025-04-10"}, "user")
    assert sources(db, "tour", ROMANCE)["start_date"] == "user"


# -- safety -----------------------------------------------------------


def test_a_failed_write_changes_neither_the_value_nor_its_source(db):
    with pytest.raises(psycopg.errors.CheckViolation):
        # name passes the trust check, then the empty string breaks a constraint
        write_sourced(db, "tour", ROMANCE, {"start_date": "2025-04-12", "name": ""}, "user")
    assert rows(db, "SELECT name, start_date::text FROM tour WHERE id = %s", ROMANCE) == [
        ("Romance Tour", "2025-04-11")
    ]
    assert sources(db, "tour", ROMANCE)["start_date"] == "ticketmaster"


def test_the_value_is_rolled_back_if_recording_its_source_fails(db, monkeypatch):
    """The value and its source are written together or not at all."""

    def fail(*args):
        raise RuntimeError("could not record the source")

    monkeypatch.setattr(provenance, "_record_sources", fail)
    with pytest.raises(RuntimeError):
        write_sourced(db, "tour", ROMANCE, {"name": "Changed"}, "user")
    assert one(db, "SELECT name FROM tour WHERE id = %s", ROMANCE) == "Romance Tour"

    with pytest.raises(RuntimeError):
        create_sourced(db, "tour", {"artist_id": FONTAINES, "name": "Half Made"}, "user")
    assert one(db, "SELECT count(*) FROM tour WHERE name = 'Half Made'") == 0


def test_only_listed_columns_can_be_written(db):
    with pytest.raises(ValueError, match="is_fallback"):
        write_sourced(db, "tour", ROMANCE, {"is_fallback": True}, "user")
    with pytest.raises(ValueError, match="unknown kind"):
        write_sourced(db, "app_user", uid("f", 1), {"handle": "x"}, "user")


def test_writing_to_a_row_that_does_not_exist_is_an_error(db):
    with pytest.raises(LookupError):
        write_sourced(db, "tour", uid("c", 99), {"name": "Ghost"}, "user")


# -- the point of all this --------------------------------------------


def test_the_kill_switch_removes_what_the_helper_wrote(db):
    """A tour created through the helper from setlist.fm alone, and
    touched by nobody, goes when setlist.fm goes."""
    tour = create_sourced(
        db,
        "tour",
        {"artist_id": FONTAINES, "name": "Skinty Fia Tour"},
        "setlistfm",
        source_id="slfm-tour-skinty",
    )
    db.execute("SELECT * FROM kill_source('setlistfm')")
    assert one(db, "SELECT count(*) FROM tour WHERE id = %s", tour) == 0
    assert one(db, "SELECT count(*) FROM field_source WHERE entity_id = %s", tour) == 0
