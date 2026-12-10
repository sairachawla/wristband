# db

`migrations/` holds the schema as plain SQL, applied in filename order by
dbmate. Each file has an `up` section and a `down` section that undoes it.

| File | What it is |
|---|---|
| `20261204000001_core.sql` | Every table, type, view and helper function in v1. |
| `20261204000002_kill_switch.sql` | `kill_source(source)`: removes one outside source. |

The test fixture is `backend/tests/fixtures/catalog.sql`: invented data, one row
per case the kill switch must get right.

## Provenance

Two tables record where data came from:

- `external_ref`: an entity's id in an outside system.
- `field_source`: which source supplied the current value of one column of one
  row. The sources are `musicbrainz`, `setlistfm`, `ticketmaster`, `user` (a
  person told us) and `internal` (we derived it).

Anything that writes a sourced value must write its `field_source` row in the
same transaction. A value with no `field_source` row is invisible to the kill
switch.

## What the kill switch does

```sql
BEGIN;
SELECT * FROM kill_source('setlistfm');   -- returns a count per step
COMMIT;
```

One rule decides everything: **something survives only if someone other than
the dead source vouches for it**, meaning another source also knows it, or a
person logged it, reviewed it or typed it in.

| Case | Outcome |
|---|---|
| Setlist it supplied, untouched by anyone | Deleted |
| Setlist a person typed or corrected | Kept |
| Show only it knew, nobody logged | Deleted, with its line-up |
| Show only it knew, somebody logged | Kept. Venue and date are now recorded as `user`: the person who logged it is the one saying it happened |
| Show another source also knows, nobody logged | Kept, but loses a tour assignment it supplied |
| Show somebody logged, tour assignment from it | Keeps the tour. They chose that night from that tour's dates, and their review hangs off the tour |
| Tour only it knew, no shows left, nobody reviewed or ranked it | Deleted |
| Any other tour whose name it supplied | Name becomes `Artist YYYY`, `is_fallback` is set |
| Venue or artist only it knew, no longer used by anything | Deleted |
| Songs a person marked on a setlist that gets deleted | Kept. `attendance_song` stores titles, not links |

Running it a second time changes nothing.

**A note on setlist.fm.** The tests use `setlistfm` as the source being
removed, and the `source_name` enum keeps that value, but setlist.fm data is
never written to the catalog: its terms forbid retaining it, so it is a live
lookup only (see `docs/ARCHITECTURE.md`). The kill switch stays as insurance
for the sources we do store, Ticketmaster and MusicBrainz, whose terms we
should read with the same care before relying on them.

## Schema decisions worth knowing

- **A show's identity is room, night and slot.** Not its tour, which the
  community will correct over time. Two partial unique indexes enforce it, one
  for shows with a known room and one for shows without.
- **The night turns over at 6am local.** `night_of(timestamp, timezone)` puts a
  1am set on the night before.
- **Upcoming attendance is private by default, and that is computed, not
  stored.** `attendance_effective` works out from the show's date whether a log
  is upcoming (mutuals only) or past (public), unless the user chose a
  visibility. A stored "is future" flag would go stale the morning after.
- **No seat number column exists**, and ticket price is never public.
- **A festival edition is a tour** with no single artist, so festival sets need
  nothing special.
- **No PostGIS.** Venues store latitude, longitude and a geohash;
  `geo_distance_m()` covers the one thing v1 needs distance for, which is
  scoring venue match candidates.

## How the tests were checked

A passing suite proves little until it has been seen to fail. The kill switch
was broken four ways (deleting logged shows, clearing the tour on logged shows,
keeping setlist.fm's tour names, keeping unlogged setlist.fm-only shows) and
each break failed between two and seven tests.
