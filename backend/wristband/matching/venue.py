#!/usr/bin/env python3
"""
Created on Fri Dec  4 17:21:39 2026

@author: sairachawla
"""

## importing necessary libraries
import re
from difflib import SequenceMatcher

# import numpy as np
from geopy.distance import geodesic

# from sentence_transformers import SentenceTransformer
from rapidfuzz import fuzz
from rapidfuzz.distance import JaroWinkler

MERGE_AT = 0.95  # at or above this, promotion merges automatically
NEW_BELOW = 0.35  # below this, promotion creates a new venue


def jaccard(a, b):
    A, B = set(a.lower().split()), set(b.lower().split())
    if not A and not B:
        return 0.0
    return len(A & B) / len(A | B)


def clean(name: str) -> str:
    """Lowercase, drop punctuation, collapse spaces. Keeps letters in any script."""
    return re.sub(r"\s+", " ", re.sub(r"[^\w ]", "", name.casefold())).strip()


def score(staged, existing) -> float:
    """uses similarity scores across various features and returns a value between 1 and 0
    1 being the exact same venue and 0 being completely different venue
    """
    if staged["country"] != existing["country"]:
        return 0.0

    ## first calculate the distance between staged and existing venues
    coords = (staged["lat"], staged["lng"], existing["lat"], existing["lng"])
    if any(c is None for c in coords):
        dist_sim = 0.5
    else:
        meters_dist = geodesic(coords[:2], coords[2:]).m
        if meters_dist > 50_000:
            return 0.0
        dist_sim = (
            1.0
            if meters_dist < 50
            else 0.7
            if meters_dist < 500
            else 0.3
            if meters_dist < 5000
            else 0.1
        )

    ## calculating similarity in venue names using 3 different techniques
    staged_name = clean(staged["name"])
    name_sim_combined = 0.0
    for n in existing["names"]:
        existing_name = clean(n)
        if not staged_name or not existing_name:
            continue
        lcs = SequenceMatcher(None, staged_name, existing_name).ratio()
        jaccard_sim = jaccard(staged_name, existing_name)
        token_sim = fuzz.token_set_ratio(staged_name, existing_name) / 100
        jaro_sim = JaroWinkler.similarity(staged_name, existing_name)
        name_sim_combined = max(name_sim_combined, lcs, jaccard_sim, token_sim, jaro_sim)
    # print(name_sim_combined)

    if name_sim_combined > 0.95:
        dist_sim = max(dist_sim, 0.5)

    score = name_sim_combined * dist_sim
    return score


##TEST
# for p in sorted(PAIRS, key=lambda p: score(p["staged"], p["existing"])):
#     print(f'{score(p["staged"], p["existing"]):.2f}  {p["same"]!s:5}  {p["id"]}')
