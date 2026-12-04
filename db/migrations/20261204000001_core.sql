-- migrate:up

-- ============================================================
-- Wristband: core schema
--
-- Four commitments this schema exists to enforce:
--
--   1. We own every canonical row. Outside sources attach through
--      external_ref and field_source, never as a primary key.
--   2. Provenance is per field. One source can be removed without
--      taking shared rows down with it (see db/kill_switch.sql).
--   3. Merges are events. An absorbed id redirects for ever.
--   4. A review belongs to a tour, attendance belongs to a show,
--      and a score is derived from comparisons, never typed.
--
-- Needs only stock extensions (pgcrypto, pg_trgm, citext).
-- ============================================================


CREATE EXTENSION IF NOT EXISTS pgcrypto;
CREATE EXTENSION IF NOT EXISTS pg_trgm;
CREATE EXTENSION IF NOT EXISTS citext;

-- ------------------------------------------------------------
-- enums
-- ------------------------------------------------------------

CREATE TYPE entity_kind AS ENUM
  ('artist', 'venue', 'tour', 'show', 'setlist');

-- 'user' means a person told us. 'internal' means we derived it.
CREATE TYPE source_name AS ENUM
  ('musicbrainz', 'setlistfm', 'ticketmaster', 'user', 'internal');

CREATE TYPE tour_kind     AS ENUM ('tour', 'residency', 'festival_edition');
CREATE TYPE show_status   AS ENUM ('scheduled', 'completed', 'cancelled', 'postponed');
CREATE TYPE billing       AS ENUM ('headliner', 'support', 'opener', 'festival_set');
CREATE TYPE position_type AS ENUM
  ('pit', 'ga_floor', 'reserved', 'lawn', 'balcony', 'box', 'standing');
CREATE TYPE ga_zone       AS ENUM ('barricade', 'mid_floor', 'back_bar', 'soundboard');
CREATE TYPE price_kind    AS ENUM ('face_value', 'resale', 'comped');
CREATE TYPE visibility    AS ENUM ('public', 'mutuals', 'private');
CREATE TYPE follow_status AS ENUM ('pending', 'accepted');
CREATE TYPE attendance_confidence AS ENUM
  ('self_claimed', 'corroborated', 'ticket_verified', 'live_logged');
CREATE TYPE staging_status AS ENUM
  ('pending', 'auto_accepted', 'queued_for_review', 'rejected', 'promoted');

-- ------------------------------------------------------------
-- people and the social graph
-- ------------------------------------------------------------

CREATE TABLE app_user (
    id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    handle        citext NOT NULL UNIQUE,
    display_name  text,
    home_city     text,
    -- the user's private forward-to address for ticket emails
    import_token  text UNIQUE,
    is_private    boolean  NOT NULL DEFAULT false,
    -- earned through accepted edits; will gate tour and venue edits
    content_trust smallint NOT NULL DEFAULT 0,
    created_at    timestamptz NOT NULL DEFAULT now()
);

-- One direction per row. A private account's follows start pending.
CREATE TABLE follow (
    follower_id uuid NOT NULL REFERENCES app_user(id) ON DELETE CASCADE,
    followee_id uuid NOT NULL REFERENCES app_user(id) ON DELETE CASCADE,
    status      follow_status NOT NULL DEFAULT 'accepted',
    created_at  timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (follower_id, followee_id),
    CHECK (follower_id <> followee_id)
);
CREATE INDEX follow_followee_idx ON follow (followee_id, status);

CREATE TABLE block (
    blocker_id uuid NOT NULL REFERENCES app_user(id) ON DELETE CASCADE,
    blocked_id uuid NOT NULL REFERENCES app_user(id) ON DELETE CASCADE,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (blocker_id, blocked_id),
    CHECK (blocker_id <> blocked_id)
);

-- The friends tier. Derived from two accepted follows, never stored.
CREATE VIEW mutual_follow AS
SELECT f.follower_id AS user_id, f.followee_id AS other_id
FROM follow f
JOIN follow g ON g.follower_id = f.followee_id
             AND g.followee_id = f.follower_id
WHERE f.status = 'accepted' AND g.status = 'accepted';

-- ------------------------------------------------------------
-- provenance
-- ------------------------------------------------------------

-- Where an entity is known in an outside system.
CREATE TABLE external_ref (
    kind       entity_kind NOT NULL,
    entity_id  uuid        NOT NULL,
    source     source_name NOT NULL,
    source_id  text        NOT NULL,
    source_url text,
    fetched_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (source, kind, source_id),
    CHECK (source NOT IN ('user', 'internal'))
);
CREATE INDEX external_ref_entity_idx ON external_ref (kind, entity_id);

-- Which source supplied the current value of one column of one row.
-- One row per field, so "everything setlist.fm gave us" is a plain
-- indexed lookup and removing it is a plain DELETE.
CREATE TABLE field_source (
    kind      entity_kind NOT NULL,
    entity_id uuid        NOT NULL,
    field     text        NOT NULL,
    source    source_name NOT NULL,
    set_at    timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (kind, entity_id, field)
);
CREATE INDEX field_source_source_idx ON field_source (source, kind);

CREATE TABLE merge_event (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    kind        entity_kind NOT NULL,
    survivor_id uuid NOT NULL,
    absorbed_id uuid NOT NULL,
    actor_id    uuid REFERENCES app_user(id) ON DELETE SET NULL,
    reason      text,
    reverted_at timestamptz,
    created_at  timestamptz NOT NULL DEFAULT now(),
    CHECK (survivor_id <> absorbed_id)
);

-- Old ids keep resolving after a merge.
CREATE TABLE entity_alias (
    kind         entity_kind NOT NULL,
    alias_id     uuid NOT NULL,
    canonical_id uuid NOT NULL,
    PRIMARY KEY (kind, alias_id),
    CHECK (alias_id <> canonical_id)
);

-- ------------------------------------------------------------
-- artists
-- ------------------------------------------------------------

CREATE TABLE artist (
    id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    name           text NOT NULL CHECK (name <> ''),
    sort_name      text,
    disambiguation text,          -- tells same-name artists apart
    created_at     timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX artist_name_trgm ON artist USING gin (name gin_trgm_ops);

-- ------------------------------------------------------------
-- venues: a building, the names it has had, the rooms inside it
-- ------------------------------------------------------------

CREATE TABLE venue (
    id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    lat        double precision NOT NULL CHECK (lat BETWEEN -90 AND 90),
    lng        double precision NOT NULL CHECK (lng BETWEEN -180 AND 180),
    geohash    text,              -- blocking key for entity resolution
    address    text,
    city       text    NOT NULL,
    region     text,
    country    char(2) NOT NULL,
    timezone   text    NOT NULL,  -- IANA name; decides which night a show is
    created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX venue_city_idx    ON venue (country, city);
CREATE INDEX venue_geohash_idx ON venue (geohash text_pattern_ops);

-- A sponsorship rename is a new row here, not a new venue.
CREATE TABLE venue_name (
    id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    venue_id   uuid NOT NULL REFERENCES venue(id) ON DELETE CASCADE,
    name       text NOT NULL CHECK (name <> ''),
    valid_from date,
    valid_to   date,              -- null: still in use
    CHECK (valid_from IS NULL OR valid_to IS NULL OR valid_from <= valid_to)
);
CREATE INDEX venue_name_venue_idx ON venue_name (venue_id);
CREATE INDEX venue_name_trgm ON venue_name USING gin (name gin_trgm_ops);

CREATE TABLE room (
    id       uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    venue_id uuid NOT NULL REFERENCES venue(id) ON DELETE CASCADE,
    name     text NOT NULL,
    capacity int CHECK (capacity > 0),
    UNIQUE (venue_id, name)
);

-- ------------------------------------------------------------
-- tours
-- A festival edition is a tour with no single artist, so a
-- festival set needs no column of its own on show.
-- ------------------------------------------------------------

CREATE TABLE tour (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    artist_id   uuid REFERENCES artist(id),
    name        text NOT NULL CHECK (name <> ''),
    kind        tour_kind NOT NULL DEFAULT 'tour',
    start_date  date,
    end_date    date,
    -- true when the name is our "Artist 2019" stand-in, not a real one
    is_fallback boolean NOT NULL DEFAULT false,
    created_by  uuid REFERENCES app_user(id) ON DELETE SET NULL,
    created_at  timestamptz NOT NULL DEFAULT now(),
    CHECK (kind = 'festival_edition' OR artist_id IS NOT NULL)
);
CREATE INDEX tour_artist_idx ON tour (artist_id);
CREATE INDEX tour_name_trgm  ON tour USING gin (name gin_trgm_ops);

CREATE TABLE tour_leg (
    id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tour_id    uuid NOT NULL REFERENCES tour(id) ON DELETE CASCADE,
    name       text NOT NULL,
    start_date date,
    end_date   date
);
CREATE INDEX tour_leg_tour_idx ON tour_leg (tour_id);

-- ------------------------------------------------------------
-- shows
--
-- A show's identity is the physical event: this room (or this
-- building, when the room is unknown), this night, this slot.
-- Which tour it belongs to is NOT identity. The community will
-- correct tour assignments, and a key that moves is not a key.
-- ------------------------------------------------------------

CREATE TABLE show (
    id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    venue_id      uuid NOT NULL REFERENCES venue(id),
    room_id       uuid REFERENCES room(id) ON DELETE SET NULL,
    tour_id       uuid REFERENCES tour(id),
    tour_leg_id   uuid REFERENCES tour_leg(id) ON DELETE SET NULL,
    -- the night it belongs to; see night_of() for the 6am rule
    local_date    date NOT NULL,
    doors_at      timestamptz,
    -- 1 for the only show that night, 2 for a late show, and so on
    day_sequence  smallint NOT NULL DEFAULT 1 CHECK (day_sequence > 0),
    status        show_status NOT NULL DEFAULT 'completed',
    -- a postponed show keeps its own row and points at its replacement
    superseded_by uuid REFERENCES show(id) ON DELETE SET NULL,
    created_at    timestamptz NOT NULL DEFAULT now(),
    CHECK (superseded_by IS NULL OR superseded_by <> id)
);
CREATE UNIQUE INDEX show_identity_room
    ON show (room_id, local_date, day_sequence) WHERE room_id IS NOT NULL;
CREATE UNIQUE INDEX show_identity_venue
    ON show (venue_id, local_date, day_sequence) WHERE room_id IS NULL;
CREATE INDEX show_date_idx       ON show (local_date);
CREATE INDEX show_tour_idx       ON show (tour_id);
CREATE INDEX show_venue_date_idx ON show (venue_id, local_date);

CREATE TABLE show_artist (
    show_id   uuid NOT NULL REFERENCES show(id) ON DELETE CASCADE,
    artist_id uuid NOT NULL REFERENCES artist(id),
    billing   billing NOT NULL,
    set_order smallint,
    PRIMARY KEY (show_id, artist_id)
);
CREATE INDEX show_artist_artist_idx ON show_artist (artist_id);

-- ------------------------------------------------------------
-- setlists
-- ------------------------------------------------------------

CREATE TABLE setlist (
    id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    show_id        uuid NOT NULL REFERENCES show(id) ON DELETE CASCADE,
    artist_id      uuid NOT NULL REFERENCES artist(id),
    -- set when a person entered or corrected it
    contributed_by uuid REFERENCES app_user(id) ON DELETE SET NULL,
    created_at     timestamptz NOT NULL DEFAULT now(),
    UNIQUE (show_id, artist_id)
);

CREATE TABLE setlist_song (
    setlist_id uuid NOT NULL REFERENCES setlist(id) ON DELETE CASCADE,
    position   smallint NOT NULL CHECK (position > 0),
    title      text NOT NULL,
    is_encore  boolean NOT NULL DEFAULT false,
    is_cover   boolean NOT NULL DEFAULT false,
    note       text,
    PRIMARY KEY (setlist_id, position)
);

-- ------------------------------------------------------------
-- attendance: one person at one show
-- ------------------------------------------------------------

CREATE TABLE attendance (
    id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id    uuid NOT NULL REFERENCES app_user(id) ON DELETE CASCADE,
    show_id    uuid NOT NULL REFERENCES show(id) ON DELETE CASCADE,

    -- Always 'self_claimed' in v1. Verification is deferred; the
    -- column is here so turning it on later is not a backfill.
    confidence attendance_confidence NOT NULL DEFAULT 'self_claimed',

    -- Null means "use the default", which depends on whether the
    -- show has happened yet. See attendance_effective.
    visibility visibility,

    note       text,               -- what happened that night

    -- Where they stood. There is no seat column on purpose: a
    -- section on a date is a few hundred people, a seat is one.
    position   position_type,
    section    text,
    ga_zone    ga_zone,

    -- What they paid. Private always: never on a profile, and only
    -- ever aggregated above a minimum number of reports.
    price_amount   numeric(10,2) CHECK (price_amount >= 0),
    price_currency char(3),
    price_kind     price_kind,

    -- Order among this user's nights of one tour. A float, so moving
    -- a night is one UPDATE to a midpoint value.
    night_rank double precision,

    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (user_id, show_id),
    CHECK ((price_amount IS NULL) = (price_currency IS NULL)),
    CHECK (ga_zone IS NULL OR position IN ('pit', 'ga_floor', 'standing'))
);
CREATE INDEX attendance_show_idx ON attendance (show_id);
CREATE INDEX attendance_user_recent_idx ON attendance (user_id, created_at DESC);

-- The songs that landed for this person. Titles are copied in, not
-- linked to setlist_song, so they outlive the setlist they came from.
CREATE TABLE attendance_song (
    attendance_id uuid NOT NULL REFERENCES attendance(id) ON DELETE CASCADE,
    title         text NOT NULL,
    PRIMARY KEY (attendance_id, title)
);

-- ------------------------------------------------------------
-- reviews and ranking
-- ------------------------------------------------------------

CREATE TABLE review (
    id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id      uuid NOT NULL REFERENCES app_user(id) ON DELETE CASCADE,
    tour_id      uuid NOT NULL REFERENCES tour(id) ON DELETE CASCADE,
    body         text,
    sound        smallint CHECK (sound BETWEEN 1 AND 5),
    crowd        smallint CHECK (crowd BETWEEN 1 AND 5),
    would_repeat boolean,
    created_at   timestamptz NOT NULL DEFAULT now(),
    updated_at   timestamptz NOT NULL DEFAULT now(),
    UNIQUE (user_id, tour_id)
);
CREATE INDEX review_tour_idx ON review (tour_id);

-- Append-only, and the source of truth for every ranking.
CREATE TABLE comparison (
    id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id    uuid NOT NULL REFERENCES app_user(id) ON DELETE CASCADE,
    tour_a     uuid NOT NULL REFERENCES tour(id) ON DELETE CASCADE,
    tour_b     uuid NOT NULL REFERENCES tour(id) ON DELETE CASCADE,
    -- null: "too close to call", which is still information
    winner     uuid REFERENCES tour(id) ON DELETE CASCADE,
    created_at timestamptz NOT NULL DEFAULT now(),
    CHECK (tour_a <> tour_b),
    CHECK (winner IS NULL OR winner IN (tour_a, tour_b))
);
CREATE INDEX comparison_user_idx ON comparison (user_id, created_at DESC);

-- A user's ranked list. Written by the ranking engine from
-- comparison rows; never typed by anyone.
CREATE TABLE user_tour_rank (
    user_id     uuid NOT NULL REFERENCES app_user(id) ON DELETE CASCADE,
    tour_id     uuid NOT NULL REFERENCES tour(id) ON DELETE CASCADE,
    position    int NOT NULL CHECK (position > 0),
    score       numeric(4,2) CHECK (score BETWEEN 0 AND 10),
    computed_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, tour_id),
    UNIQUE (user_id, position) DEFERRABLE INITIALLY DEFERRED
);

-- The cross-user fit. Empty until the comparison graph connects.
CREATE TABLE tour_score (
    tour_id       uuid PRIMARY KEY REFERENCES tour(id) ON DELETE CASCADE,
    strength      numeric(6,3),
    strength_sd   numeric(6,3),
    n_comparisons int NOT NULL DEFAULT 0,
    n_attendees   int NOT NULL DEFAULT 0,
    computed_at   timestamptz NOT NULL DEFAULT now()
);

-- ------------------------------------------------------------
-- ingestion
-- ------------------------------------------------------------

CREATE TABLE ingest_staging (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    source      source_name NOT NULL,
    kind        entity_kind NOT NULL,
    source_id   text,
    payload     jsonb NOT NULL,      -- already normalized to our shape
    match_score real,
    matched_id  uuid,
    status      staging_status NOT NULL DEFAULT 'pending',
    fetched_at  timestamptz NOT NULL DEFAULT now(),
    resolved_at timestamptz
);
CREATE INDEX ingest_staging_status_idx ON ingest_staging (status, kind);
CREATE INDEX ingest_staging_source_idx ON ingest_staging (source, source_id);

-- Each human call in the review queue is a labeled pair: the
-- training set for a learned matcher later.
CREATE TABLE match_decision (
    id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    staging_id   uuid REFERENCES ingest_staging(id) ON DELETE SET NULL,
    kind         entity_kind NOT NULL,
    candidate_id uuid,
    is_match     boolean NOT NULL,
    features     jsonb,
    actor_id     uuid REFERENCES app_user(id) ON DELETE SET NULL,
    created_at   timestamptz NOT NULL DEFAULT now()
);

-- ------------------------------------------------------------
-- functions and views
-- ------------------------------------------------------------

-- Which night a moment belongs to, in a venue's time zone. The day
-- turns over at 6am, so a set that starts at 1am counts as the
-- night before.
CREATE FUNCTION night_of(ts timestamptz, tz text) RETURNS date
LANGUAGE sql STABLE PARALLEL SAFE AS $$
    SELECT ((ts AT TIME ZONE tz) - interval '6 hours')::date;
$$;

-- The name a venue went by on a date: the name the person who was
-- there remembers. Falls back to the newest name if none covers it.
CREATE FUNCTION venue_name_on(v uuid, d date) RETURNS text
LANGUAGE sql STABLE PARALLEL SAFE AS $$
    SELECT name FROM venue_name
    WHERE venue_id = v
    ORDER BY ((valid_from IS NULL OR valid_from <= d)
          AND (valid_to   IS NULL OR valid_to   >= d)) DESC,
             valid_from DESC NULLS LAST
    LIMIT 1;
$$;

-- Great-circle distance in metres. All v1 needs distance for is
-- scoring venue match candidates, so no PostGIS.
CREATE FUNCTION geo_distance_m(
    lat1 double precision, lng1 double precision,
    lat2 double precision, lng2 double precision
) RETURNS double precision
LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
    SELECT 6371000 * 2 * asin(sqrt(
        power(sin(radians(lat2 - lat1) / 2), 2)
      + cos(radians(lat1)) * cos(radians(lat2))
      * power(sin(radians(lng2 - lng1) / 2), 2)));
$$;

-- Who may see each attendance row, before blocks and private
-- accounts are applied. "Upcoming" is computed from the show's date
-- every time, never stored: a ticket for tonight is a location
-- feed until the night is over, and an ordinary memory after.
CREATE VIEW attendance_effective AS
SELECT a.id AS attendance_id,
       a.user_id,
       a.show_id,
       s.local_date >= night_of(now(), v.timezone) AS is_upcoming,
       coalesce(
           a.visibility,
           CASE WHEN s.local_date >= night_of(now(), v.timezone)
                THEN 'mutuals' ELSE 'public' END::visibility
       ) AS visibility
FROM attendance a
JOIN show  s ON s.id = a.show_id
JOIN venue v ON v.id = s.venue_id;


-- migrate:down

DROP VIEW attendance_effective;
DROP VIEW mutual_follow;
DROP FUNCTION geo_distance_m(double precision, double precision, double precision, double precision);
DROP FUNCTION venue_name_on(uuid, date);
DROP FUNCTION night_of(timestamptz, text);

DROP TABLE match_decision, ingest_staging,
           tour_score, user_tour_rank, comparison, review,
           attendance_song, attendance,
           setlist_song, setlist, show_artist, show,
           tour_leg, tour, room, venue_name, venue, artist,
           entity_alias, merge_event, field_source, external_ref,
           block, follow, app_user;

DROP TYPE staging_status, attendance_confidence, follow_status, visibility,
          price_kind, ga_zone, position_type, billing, show_status,
          tour_kind, source_name, entity_kind;
