# Wristband: architecture and working agreement

Agreed 4 December 2026 by Saira and Claude. Change it by pull request.

## What Wristband is

A concert log. You record the shows you went to, rank the tours against each
other, and keep a history worth looking back at.

## The three deployed pieces

| Piece | Built with | Job |
|---|---|---|
| Web | Next.js (TypeScript) | Draws the screens and calls the API. Holds no business logic and never touches the database. |
| API | FastAPI (Python 3.12) | Checks who is asking, runs the logic, reads and writes the database. |
| Database | Postgres 16 | Stores everything and enforces the rules that must never be broken. |

Scheduled jobs (ingestion, the cross-user ranking fit) run from the same Python
package as the API.

## Repo layout

```
db/migrations/        schema changes, applied with dbmate
backend/wristband/    one Python package for the API and the jobs
  routes/             HTTP endpoints, kept thin
  ranking/            personal and cross-user ranking
  matching/           entity matching
  onboarding/         onboarding candidates
  ingest/             source adapters, staging, ticket email parsing
  db/                 SQL queries and the provenance helper
backend/tests/
web/                  the Next.js app
docs/
```

## The parts and who owns each

The owner writes it. The other person reviews it.

| # | Part | What it is for | Owner |
|---|---|---|---|
| 1 | Schema and migrations | Defines every table and the rules the database enforces. | Claude |
| 2 | Kill switch | Removes everything one outside source gave us while keeping the app working. | Claude |
| 3 | Source adapters | Fetch artists, venues and shows from MusicBrainz and Ticketmaster into our format, and look up setlist.fm live at search time without storing it. | Claude |
| 4 | Staging and promotion | Holds fetched records, then writes accepted ones into the catalog with their provenance. | Claude |
| 5 | Entity matching | Decides whether a fetched record is something we already have, so one venue is not stored twice. | Saira |
| 6 | Personal ranking | Places a newly logged tour in a user's ranked list by comparison, and maps position to a score out of 10. | Saira |
| 7 | Cross-user ranking | Combines everyone's comparisons into one score per tour. | Saira |
| 8 | Onboarding candidates | Guesses which past shows a new user probably attended, so they can fill a profile by tapping. | Saira |
| 9 | Ticket email parsing | Turns forwarded ticket confirmations into logged shows. | Claude |
| 10 | API | The only door between the app and the database. | Claude |
| 11 | Web app | The screens. | Claude |
| 12 | Auth, follows, feed, privacy | Sign-in, the follow graph, the feed, and who may see which log. | Claude |
| 13 | Review queue | Where a person settles the matches part 5 was unsure about. | Claude |
| 14 | CI and deploy | Runs the tests on every pull request and ships the services. | Claude |

### The boundary between parts 6 and 10

The ranking code is plain Python with no HTTP and no SQL in it. It takes a
user's ranked list and the answers given so far, and returns either the next
comparison to ask or the final position. The API stores each answer as a
`comparison` row and calls it again.

## Structural decisions

1. **Migrations are plain SQL files run by dbmate.** The schema relies on
   PL/pgSQL functions, partial unique indexes and views, which schema
   generators cannot see.
2. **Python reaches the database with raw SQL through psycopg.** No ORM.
3. **All business logic lives in the API.** The web app is UI only.
4. **One repo.**
5. **Python tooling:** Python 3.12, uv, ruff, pytest, and pydantic models at
   every boundary.
6. **The provenance rule.** Any code that writes a value it got from an outside
   source writes the matching `field_source` row in the same transaction,
   through the shared helper in `wristband/db`. A value without one is
   invisible to the kill switch.
7. **When sources disagree, one global order of trust decides:** user, then
   MusicBrainz, Ticketmaster, setlist.fm, then values we derived ourselves. A
   source may overwrite a field only if it ranks at least as high as whoever
   set it. If one order proves wrong for some field, we move to an order per
   field.

## How we work

- `main` is protected. Every change is a pull request.
- Each pull request opens with a short design note: the approach, what was
  rejected, what is uncertain.
- CI must pass, and the other person reviews before merge.
- We agree a structural decision here before either of us builds on it.
- PRs are merged with a merge commit, never squashed or rebased.
- Claude uses a short-lived branch per change. Saira works on one long-lived
  branch, `saira-local`, with one piece of work in flight at a time, and
  pulls `main` into it after every merge.

## Product decisions already made

- A review belongs to a tour. Attendance belongs to a show. A user can log
  several nights of one tour.
- Scores are derived from "which was better?" comparisons. Nobody types one.
- We own the catalog. Every value in it records which source supplied it, and
  `kill_source()` can remove a source (see `db/README.md`).
- **setlist.fm is a live lookup, never stored.** Its API terms forbid retaining
  its data beyond short-term caching and require passing it to users as it
  arrives, and the licence is non-commercial only. So we call the API at
  search time, show results with attribution and the links the API provides,
  and keep nothing. When a user logs a show they found that way, we create our
  own show row from what they attest (artist, venue, date), sourced as `user`.
  Setlists are shown live at log time; we store only the song titles the user
  taps, as their own record. No setlist.fm record ever enters
  `ingest_staging` or the catalog. (Decided 9 December 2026 after reading the
  terms; Saira may ask setlist.fm for a licence.)
- **The logging flow's fast path is five steps:** search, pick the night, rate,
  compare, tear. Position, songs, note, review and price are offered after the
  tear, never before it.
- Tours are maintained by the community, because no source has reliable tour
  names.
- No proof of attendance in v1.
- Launch in one city first.
- Upcoming attendance is visible to mutuals only by default. No seat numbers.
  Ticket price is always private.
- Follows are one-directional, mutual follows are the friends tier, and the
  feed is chronological.

## Not decided yet

- Database host and auth provider. Decide when the web app starts.
- Where historical shows come from, now that setlist.fm is not stored.
  Ticketmaster covers upcoming shows only, so a user's past shows come from
  what they add themselves and from live setlist.fm lookups at log time. The
  onboarding recognition grid (part 8) needs a stored history to draw from and
  does not have one yet.
