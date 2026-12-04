"""The kill switch test.

We enrich from setlist.fm under its non-commercial terms and intend to
be able to stop. That intention is only real if it runs. These tests
remove everything setlist.fm gave us and check two things: that it is
actually gone, and that nothing a person put in went with it.

If this file fails, the product depends on setlist.fm.

Fixture ids (see backend/tests/fixtures/catalog.sql): uid('d', 4) is show d4.
"""

import psycopg
import pytest
from conftest import one, rows, uid

SAIRA = uid("f", 1)


@pytest.fixture()
def killed(db):
    """The fixture database after setlist.fm has been removed."""
    db.execute("SELECT * FROM kill_source('setlistfm')")
    return db


def count(db, table, where="true", *args):
    return one(db, f"SELECT count(*) FROM {table} WHERE {where}", *args)


# -- the source is gone ---------------------------------------------


def test_no_reference_to_the_source_remains(killed):
    assert count(killed, "external_ref", "source = 'setlistfm'") == 0
    assert count(killed, "field_source", "source = 'setlistfm'") == 0


def test_other_sources_are_untouched(killed):
    assert count(killed, "external_ref", "source = 'musicbrainz'") == 4
    assert count(killed, "external_ref", "source = 'ticketmaster'") == 3


def test_its_setlists_are_deleted(killed):
    assert count(killed, "setlist", "id = %s", uid("e", 1)) == 0
    assert count(killed, "setlist_song", "setlist_id = %s", uid("e", 1)) == 0


def test_a_show_only_it_knew_and_nobody_logged_is_deleted(killed):
    assert count(killed, "show", "id = %s", uid("d", 4)) == 0
    assert count(killed, "show_artist", "show_id = %s", uid("d", 4)) == 0
    assert count(killed, "setlist", "id = %s", uid("e", 3)) == 0


def test_a_tour_only_it_knew_and_nobody_touched_is_deleted(killed):
    assert count(killed, "tour", "id = %s", uid("c", 4)) == 0


def test_a_venue_and_artist_only_it_knew_are_deleted_once_unused(killed):
    assert count(killed, "venue", "id = %s", uid("b", 4)) == 0
    assert count(killed, "venue_name", "venue_id = %s", uid("b", 4)) == 0
    assert count(killed, "artist", "id = %s", uid("a", 5)) == 0


def test_an_artist_another_source_knows_is_kept(killed):
    """Wednesday only played the deleted show, but MusicBrainz knows them."""
    assert count(killed, "artist", "id = %s", uid("a", 4)) == 1


def test_no_provenance_points_at_a_deleted_row(killed):
    assert count(killed, "field_source f", "NOT _entity_exists(f.kind, f.entity_id)") == 0
    assert count(killed, "external_ref r", "NOT _entity_exists(r.kind, r.entity_id)") == 0


# -- nothing a person put in is lost --------------------------------


def test_every_log_review_and_comparison_survives(killed):
    assert count(killed, "attendance") == 4
    assert count(killed, "review") == 2
    assert count(killed, "comparison") == 2
    assert count(killed, "user_tour_rank") == 3


def test_a_logged_show_survives_when_only_the_source_knew_it(killed):
    """d2: setlist.fm was its only source, and Saira was there."""
    venue, date = rows(
        killed,
        "SELECT venue_name_on(venue_id, local_date), local_date FROM show WHERE id = %s",
        uid("d", 2),
    )[0]
    assert venue == "Webster Hall"
    assert str(date) == "2022-10-11"


def test_what_survives_on_a_persons_word_is_recorded_as_theirs(killed):
    sources = rows(
        killed,
        "SELECT field, source FROM field_source WHERE kind = 'show' AND entity_id = %s"
        " ORDER BY field",
        uid("d", 2),
    )
    assert sources == [("local_date", "user"), ("tour_id", "user"), ("venue_id", "user")]
    # the venue itself is kept because a logged show happened there
    assert (
        one(
            killed,
            "SELECT source FROM field_source WHERE kind = 'venue' AND entity_id = %s",
            uid("b", 2),
        )
        == "user"
    )


def test_a_logged_show_keeps_its_tour(killed):
    """d1's tour came from setlist.fm, but two people logged it under
    that tour. Clearing it would cut their log off from their review."""
    assert str(one(killed, "SELECT tour_id FROM show WHERE id = %s", uid("d", 1))) == uid("c", 1)


def test_an_unlogged_show_loses_the_tour_the_source_gave_it(killed):
    tour_id, venue_id = rows(
        killed, "SELECT tour_id, venue_id FROM show WHERE id = %s", uid("d", 5)
    )[0]
    assert tour_id is None
    assert str(venue_id) == uid("b", 1)


def test_a_setlist_a_person_typed_survives(killed):
    assert count(killed, "setlist_song", "setlist_id = %s", uid("e", 2)) == 2


def test_marked_songs_outlive_the_setlist_they_came_from(killed):
    titles = rows(
        killed,
        "SELECT s.title FROM attendance_song s JOIN attendance a ON a.id = s.attendance_id"
        " WHERE a.user_id = %s AND a.show_id = %s ORDER BY s.title",
        SAIRA,
        uid("d", 1),
    )
    assert titles == [("Closing Song",), ("Middle Song",)]


def test_private_prices_survive(killed):
    assert count(killed, "attendance", "user_id = %s AND price_amount IS NOT NULL", SAIRA) == 2


# -- tours still have names -----------------------------------------


def test_a_name_from_the_source_falls_back_to_artist_and_year(killed):
    assert rows(
        killed,
        "SELECT name, is_fallback, start_date IS NOT NULL FROM tour WHERE id = %s",
        uid("c", 1),
    ) == [("Fontaines D.C. 2025", True, True)]


def test_the_year_comes_from_the_first_show_when_the_tour_has_no_dates(killed):
    assert one(killed, "SELECT name FROM tour WHERE id = %s", uid("c", 3)) == "Alvvays 2016"


def test_a_name_a_person_typed_is_untouched(killed):
    assert rows(killed, "SELECT name, is_fallback FROM tour WHERE id = %s", uid("c", 2)) == [
        ("Hellfire Tour", False)
    ]


# -- the screens still render ---------------------------------------


def test_the_ranking_screen_renders(killed):
    ranking = rows(
        killed,
        "SELECT r.position, t.name, r.score FROM user_tour_rank r"
        " JOIN tour t ON t.id = r.tour_id WHERE r.user_id = %s ORDER BY r.position",
        SAIRA,
    )
    assert [(p, n) for p, n, _ in ranking] == [
        (1, "Hellfire Tour"),
        (2, "Fontaines D.C. 2025"),
        (3, "Alvvays 2016"),
    ]


def test_the_profile_header_is_unchanged(killed):
    assert rows(
        killed,
        "SELECT count(*), count(DISTINCT s.tour_id), count(DISTINCT s.venue_id)"
        " FROM attendance a JOIN show s ON s.id = a.show_id WHERE a.user_id = %s",
        SAIRA,
    ) == [(3, 3, 3)]


def test_every_log_can_still_draw_its_card(killed):
    """Artist, tour, venue, date and city for each of Saira's logs."""
    cards = rows(
        killed,
        """
        SELECT ar.name, t.name, venue_name_on(s.venue_id, s.local_date), s.local_date, v.city
        FROM attendance a
        JOIN show s         ON s.id = a.show_id
        JOIN venue v        ON v.id = s.venue_id
        JOIN tour t         ON t.id = s.tour_id
        JOIN show_artist sa ON sa.show_id = s.id AND sa.billing = 'headliner'
        JOIN artist ar      ON ar.id = sa.artist_id
        WHERE a.user_id = %s
        """,
        SAIRA,
    )
    assert len(cards) == 3
    assert all(all(card) for card in cards)


# -- operational ----------------------------------------------------


def test_running_it_twice_changes_nothing(killed):
    def snapshot():
        return (
            rows(killed, "SELECT id, name, is_fallback, start_date FROM tour ORDER BY id"),
            rows(killed, "SELECT id, tour_id FROM show ORDER BY id"),
            rows(killed, "SELECT kind, entity_id, field, source FROM field_source ORDER BY 1,2,3"),
        )

    before = snapshot()
    second_run = rows(killed, "SELECT step, affected FROM kill_source('setlistfm')")
    assert all(affected == 0 for _, affected in second_run)
    assert snapshot() == before


def test_it_refuses_to_kill_what_people_typed(db):
    with pytest.raises(psycopg.errors.RaiseException):
        db.execute("SELECT * FROM kill_source('user')")
