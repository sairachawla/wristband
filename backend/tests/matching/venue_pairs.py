"""Starter venue pairs for part 5 (entity matching).

Each pair is one staged record (what an outside source sent) and one
existing venue (what the catalog already holds), with a label:

    same=True    the same building, should end up as one venue
    same=False   different buildings
    same=None    not decided yet: these are definition questions for Saira

Coordinates were typed from memory and are approximate. They are good
enough for tests because what matters is the distance inside each pair.
Check any you want to rely on.

The record shape here is a placeholder. Change it freely.
Suggested home: backend/tests/matching/venue_pairs.py
"""


def staged(name, lat, lng, city="New York", country="US"):
    """A venue as an outside source describes it. lat and lng may be None."""
    return {"name": name, "lat": lat, "lng": lng, "city": city, "country": country}


def existing(names, lat, lng, city="New York", country="US"):
    """A venue in the catalog. names is every venue_name row, newest first."""
    return {"names": names, "lat": lat, "lng": lng, "city": city, "country": country}


PAIRS = [
    # ---- easy: should score very high ----
    {
        "id": "exact",
        "staged": staged("Brooklyn Steel", 40.7194, -73.9387, city="Brooklyn"),
        "existing": existing(["Brooklyn Steel"], 40.7194, -73.9387, city="Brooklyn"),
        "same": True,
        "why": "Identical. If this fails, something basic is broken.",
    },
    {
        "id": "typo",
        "staged": staged("Brookyln Steel", 40.7195, -73.9388, city="Brooklyn"),
        "existing": existing(["Brooklyn Steel"], 40.7194, -73.9387, city="Brooklyn"),
        "same": True,
        "why": "Two letters swapped, a few metres apart.",
    },
    {
        "id": "leading_the",
        "staged": staged("The Bowery Ballroom", 40.7205, -73.9936),
        "existing": existing(["Bowery Ballroom"], 40.7204, -73.9934),
        "same": True,
        "why": "Only a leading 'The' differs.",
    },
    # ---- same building, names disagree ----
    {
        "id": "abbreviation",
        "staged": staged("MSG", 40.7505, -73.9934),
        "existing": existing(["Madison Square Garden"], 40.7505, -73.9934),
        "same": True,
        "why": "Character similarity is close to zero. Only location says yes.",
    },
    {
        "id": "old_name_in_history",
        "staged": staged("PlayStation Theater", 40.7577, -73.9861),
        "existing": existing(
            ["Palladium Times Square", "PlayStation Theater", "Best Buy Theater"],
            40.7577,
            -73.9861,
        ),
        "same": True,
        "why": "Matches an old name, not the current one. Compare against every name.",
    },
    {
        "id": "new_name_not_in_history",
        "staged": staged("Palladium Times Square", 40.7577, -73.9861),
        "existing": existing(["PlayStation Theater"], 40.7577, -73.9861),
        "same": True,
        "why": "A rename we have not heard about yet. No name evidence at all.",
    },
    {
        "id": "sponsor_prefix",
        "staged": staged("The Fillmore New York at Irving Plaza", 40.7349, -73.9883),
        "existing": existing(["Irving Plaza"], 40.7349, -73.9884),
        "same": True,
        "why": "The real name is buried inside a longer sponsored one.",
    },
    {
        "id": "room_named_as_venue",
        "staged": staged("The Theater at Madison Square Garden", 40.7507, -73.9940),
        "existing": existing(["Madison Square Garden"], 40.7505, -73.9934),
        "same": True,
        "why": "A room inside the building. In our schema a venue is the building "
        "and the theater is a room row, so this is the same venue.",
    },
    {
        "id": "room_named_as_venue_2",
        "staged": staged("The Marlin Room at Webster Hall", 40.7318, -73.9892),
        "existing": existing(["Webster Hall"], 40.7318, -73.9892),
        "same": True,
        "why": "Same idea as the MSG theater, smaller building.",
    },
    # ---- same building, location disagrees ----
    {
        "id": "city_vs_borough",
        "staged": staged("Kings Theatre", 40.6460, -73.9573, city="Brooklyn"),
        "existing": existing(["Kings Theatre"], 40.6461, -73.9574, city="New York"),
        "same": True,
        "why": "Sources disagree on whether the city is Brooklyn or New York.",
    },
    {
        "id": "city_centre_coordinates",
        "staged": staged("Bowery Ballroom", 40.7128, -74.0060),
        "existing": existing(["Bowery Ballroom"], 40.7204, -73.9934),
        "same": True,
        "why": "The source gave the coordinates of New York City, not of the venue. "
        "Distance says no, name says yes.",
    },
    {
        "id": "no_coordinates",
        "staged": staged("Forest Hills Stadium", None, None, city="Forest Hills"),
        "existing": existing(["Forest Hills Stadium"], 40.7197, -73.8487, city="Queens"),
        "same": True,
        "why": "No coordinates at all, and the city strings differ.",
    },
    # ---- different buildings that look alike ----
    {
        "id": "next_door",
        "staged": staged("Arlene's Grocery", 40.7216, -73.9883),
        "existing": existing(["Pianos"], 40.7211, -73.9879),
        "same": False,
        "why": "Two clubs around the corner from each other. Distance alone says yes.",
    },
    {
        "id": "similar_name_same_borough",
        "staged": staged("Brooklyn Bowl", 40.7219, -73.9575, city="Brooklyn"),
        "existing": existing(["Brooklyn Steel"], 40.7194, -73.9387, city="Brooklyn"),
        "same": False,
        "why": "Names share most of their characters. Over a kilometre apart.",
    },
    {
        "id": "shared_word_nearby",
        "staged": staged("Brooklyn Paramount", 40.6898, -73.9813, city="Brooklyn"),
        "existing": existing(["Barclays Center"], 40.6826, -73.9754, city="Brooklyn"),
        "same": False,
        "why": "Walking distance apart in the same neighbourhood, unrelated names.",
    },
    {
        "id": "two_stadiums_one_park",
        "staged": staged("Arthur Ashe Stadium", 40.7499, -73.8470, city="Queens"),
        "existing": existing(["Citi Field"], 40.7571, -73.8458, city="Queens"),
        "same": False,
        "why": "Big venues in the same park. A loose distance cutoff would merge them.",
    },
    {
        "id": "chain_name_other_city",
        "staged": staged("House of Blues", 42.3473, -71.0950, city="Boston"),
        "existing": existing(["House of Blues"], 41.8882, -87.6290, city="Chicago"),
        "same": False,
        "why": "Identical name, different city. Name alone says yes.",
    },
    {
        "id": "same_name_other_country",
        "staged": staged("Olympia", 48.8703, 2.3283, city="Paris", country="FR"),
        "existing": existing(["Olympia Theatre"], 53.3443, -6.2661, city="Dublin", country="IE"),
        "same": False,
        "why": "Different countries. Should never reach a person.",
    },
    {
        "id": "business_moved",
        "staged": staged("Knitting Factory at Baker Falls", 40.7262, -73.9836),
        "existing": existing(["Knitting Factory Brooklyn"], 40.7143, -73.9556, city="Brooklyn"),
        "same": False,
        "why": "Same business, new building. A venue is a building in our schema, "
        "so these are two venues. Change the label if you disagree.",
    },
    # ---- not decided: what counts as one venue? ----
    {
        "id": "complex_indoor_outdoor",
        "staged": staged("The Brooklyn Mirage", 40.7107, -73.9230, city="Brooklyn"),
        "existing": existing(["Avant Gardner"], 40.7105, -73.9233, city="Brooklyn"),
        "same": True,
        "why": "An outdoor stage and an indoor hall on one site under one operator. "
        "One venue with rooms, or two venues?",
    },
    {
        "id": "festival_in_a_park",
        "staged": staged("Governors Ball Music Festival", 40.7400, -73.8407, city="Queens"),
        "existing": existing(["Flushing Meadows Corona Park"], 40.7466, -73.8448, city="Queens"),
        "same": None,  ## FIX LATER
        "why": "A source used the festival name as the venue. Is the park the venue? "
        "Park coordinates are vague by hundreds of metres.",
    },
]
