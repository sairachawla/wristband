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
