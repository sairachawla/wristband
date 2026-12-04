"""The rules the schema itself is supposed to enforce."""

import psycopg
import pytest
from conftest import one, rows, uid

SAIRA, MUTUAL = uid("f", 1), uid("f", 2)
TERMINAL_5, RENAMED = uid("b", 1), uid("b", 3)


# -- show identity --------------------------------------------------


def test_the_same_room_night_and_slot_is_one_show(db):
    with pytest.raises(psycopg.errors.UniqueViolation):
        db.execute(
            "INSERT INTO show (venue_id, local_date) VALUES (%s, '2025-04-19')",
            (TERMINAL_5,),
        )


def test_a_late_show_the_same_night_is_a_second_show(db):
    db.execute(
        "INSERT INTO show (venue_id, local_date, day_sequence) VALUES (%s, '2025-04-19', 2)",
        (TERMINAL_5,),
    )


def test_a_different_tour_does_not_make_a_different_show(db):
    """Tour is not part of identity, so it cannot dodge the dedupe."""
    with pytest.raises(psycopg.errors.UniqueViolation):
        db.execute(
            "INSERT INTO show (venue_id, local_date, tour_id) VALUES (%s, '2025-04-19', %s)",
            (TERMINAL_5, uid("c", 2)),
        )


def test_two_rooms_in_one_building_can_both_have_a_show(db):
    room_a, room_b = (
        one(db, "INSERT INTO room (venue_id, name) VALUES (%s, %s) RETURNING id", RENAMED, n)
        for n in ("Hall", "Zone One")
    )
    for room in (room_a, room_b):
        db.execute(
            "INSERT INTO show (venue_id, room_id, local_date) VALUES (%s, %s, '2024-05-01')",
            (RENAMED, room),
        )


# -- nights and names -----------------------------------------------


@pytest.mark.parametrize(
    "moment, night",
    [
        ("2025-04-19 21:00-04", "2025-04-19"),  # 9pm: that night
        ("2025-04-20 01:30-04", "2025-04-19"),  # 1:30am: still the night before
        ("2025-04-20 05:59-04", "2025-04-19"),
        ("2025-04-20 06:00-04", "2025-04-20"),  # 6am: the day turns over
    ],
)
def test_the_night_turns_over_at_6am_local(db, moment, night):
    assert str(one(db, "SELECT night_of(%s::timestamptz, 'America/New_York')", moment)) == night


def test_a_venue_reads_under_the_name_it_had_that_night(db):
    assert one(db, "SELECT venue_name_on(%s, '2016-06-04')", RENAMED) == "The Old Steelworks"
    assert one(db, "SELECT venue_name_on(%s, '2024-01-20')", RENAMED) == "Brooklyn Steel"


def test_a_date_no_name_covers_gets_the_newest_name(db):
    assert one(db, "SELECT venue_name_on(%s, '2010-01-01')", RENAMED) == "Brooklyn Steel"


def test_distance_between_two_manhattan_venues_is_about_four_km(db):
    metres = one(
        db,
        "SELECT geo_distance_m(a.lat, a.lng, b.lat, b.lng) FROM venue a, venue b"
        " WHERE a.id = %s AND b.id = %s",
        TERMINAL_5,
        uid("b", 2),
    )
    assert 4000 < metres < 4500


# -- ranking --------------------------------------------------------


def test_a_comparison_winner_must_be_one_of_the_two_tours(db):
    with pytest.raises(psycopg.errors.CheckViolation):
        db.execute(
            "INSERT INTO comparison (user_id, tour_a, tour_b, winner) VALUES (%s, %s, %s, %s)",
            (SAIRA, uid("c", 1), uid("c", 2), uid("c", 3)),
        )


def test_a_comparison_can_be_too_close_to_call(db):
    db.execute(
        "INSERT INTO comparison (user_id, tour_a, tour_b, winner) VALUES (%s, %s, %s, NULL)",
        (SAIRA, uid("c", 1), uid("c", 2)),
    )


def test_two_tours_can_swap_rank_in_one_transaction(db):
    with db.transaction():
        db.execute(
            "UPDATE user_tour_rank SET position = 3 - position"
            " WHERE user_id = %s AND position IN (1, 2)",
            (SAIRA,),
        )
    assert rows(
        db,
        "SELECT tour_id::text FROM user_tour_rank WHERE user_id = %s ORDER BY position",
        SAIRA,
    )[:2] == [(uid("c", 1),), (uid("c", 2),)]


# -- privacy --------------------------------------------------------


def _log(db, user, days_from_now, visibility=None):
    show = one(
        db,
        "INSERT INTO show (venue_id, local_date, status)"
        " VALUES (%s, night_of(now(), 'America/New_York') + %s, 'scheduled') RETURNING id",
        TERMINAL_5,
        days_from_now,
    )
    db.execute(
        "INSERT INTO attendance (user_id, show_id, visibility) VALUES (%s, %s, %s)",
        (user, show, visibility),
    )
    return rows(
        db,
        "SELECT is_upcoming, visibility FROM attendance_effective"
        " WHERE user_id = %s AND show_id = %s",
        user,
        show,
    )[0]


def test_a_past_show_is_public_by_default(db):
    assert _log(db, SAIRA, -30) == (False, "public")


def test_an_upcoming_show_is_mutuals_only_by_default(db):
    assert _log(db, SAIRA, 30) == (True, "mutuals")


def test_tonights_show_still_counts_as_upcoming(db):
    assert _log(db, SAIRA, 0) == (True, "mutuals")


def test_a_chosen_visibility_overrides_the_default(db):
    assert _log(db, SAIRA, 30, "private") == (True, "private")
    assert _log(db, SAIRA, -31, "private") == (False, "private")


def test_there_is_nowhere_to_store_a_seat_number(db):
    columns = {
        c
        for (c,) in rows(
            db,
            "SELECT column_name FROM information_schema.columns WHERE table_name = 'attendance'",
        )
    }
    assert not {"seat", "seat_number", "row"} & columns


def test_a_price_needs_a_currency(db):
    with pytest.raises(psycopg.errors.CheckViolation):
        db.execute(
            "UPDATE attendance SET price_amount = 50, price_currency = NULL WHERE id = %s",
            ("99000000-0000-4000-8000-000000000003",),
        )


def test_mutuals_are_two_accepted_follows(db):
    assert one(db, "SELECT count(*) FROM mutual_follow WHERE user_id = %s", SAIRA) == 1
    db.execute("UPDATE follow SET status = 'pending' WHERE follower_id = %s", (MUTUAL,))
    assert one(db, "SELECT count(*) FROM mutual_follow WHERE user_id = %s", SAIRA) == 0


def test_deleting_an_account_removes_everything_it_logged(db):
    db.execute("DELETE FROM app_user WHERE id = %s", (SAIRA,))
    for table in ("attendance", "review", "comparison", "user_tour_rank"):
        assert one(db, f"SELECT count(*) FROM {table} WHERE user_id = %s", SAIRA) == 0
    # what they contributed to the shared catalog stays, unsigned
    assert rows(db, "SELECT contributed_by FROM setlist WHERE id = %s", uid("e", 2)) == [(None,)]
