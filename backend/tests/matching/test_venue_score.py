"""Runs the venue scorer over the hand-labeled pairs.

The test fails only on the two expensive mistakes:
- a true match scored so low that it would be created as a duplicate
- two different venues scored so high that they would merge with no review

A pair that lands in between passes, because a person would settle it.
"""

import pytest
from venue_pairs import PAIRS

from wristband.matching.venue import score

MERGE = 0.95  # at or above this, promotion merges automatically
NEW = 0.30  # below this, promotion creates a new venue


@pytest.mark.parametrize("pair", PAIRS, ids=lambda p: p["id"])
def test_no_costly_mistakes(pair):
    if pair["same"] is None:
        pytest.skip("label not decided yet")

    s = score(pair["staged"], pair["existing"])

    assert 0.0 <= s <= 1.0
    if pair["same"]:
        assert s >= NEW, f"real match scored {s:.2f}: would become a duplicate"
    else:
        assert s < MERGE, f"different venues scored {s:.2f}: would merge automatically"


def test_name_with_no_latin_letters_does_not_crash():
    staged = {
        "name": "東京ドーム",
        "lat": 35.7056,
        "lng": 139.7519,
        "city": "Tokyo",
        "country": "JP",
    }
    existing = {**staged, "names": ["東京ドーム"]}
    assert 0.0 <= score(staged, existing) <= 1.0


def test_two_different_non_latin_venues_do_not_merge():
    tokyo_dome = {
        "name": "東京ドーム",
        "lat": 35.7056,
        "lng": 139.7519,
        "city": "Tokyo",
        "country": "JP",
    }
    korakuen_hall = {
        "names": ["後楽園ホール"],
        "lat": 35.7056,
        "lng": 139.7521,
        "city": "Tokyo",
        "country": "JP",
    }
    assert score(tokyo_dome, korakuen_hall) < MERGE


BY_ID = {p["id"]: p for p in PAIRS}


@pytest.mark.parametrize("pair_id", ["exact", "typo", "leading_the", "old_name_in_history"])
def test_clear_matches_merge(pair_id):
    pair = BY_ID[pair_id]
    assert score(pair["staged"], pair["existing"]) >= MERGE


@pytest.mark.parametrize("pair_id", ["chain_name_other_city", "same_name_other_country"])
def test_clear_non_matches_are_new(pair_id):
    pair = BY_ID[pair_id]
    assert score(pair["staged"], pair["existing"]) < NEW
