-- ============================================================
-- Wristband: test fixture
--
-- Invented data. Each case the kill switch has to get right is
-- here once, and the ids say what a row is:
--   a = artist, b = venue, c = tour, d = show, e = setlist, f = user
--
-- Shows
--   d1  Ticketmaster found it; setlist.fm gave its tour; two people
--       logged it                       -> kept, keeps its tour
--   d2  every field from setlist.fm and no other source knows it;
--       one person logged it            -> kept, fields become 'user'
--   d3  entered by a person, in a building that was later renamed
--                                       -> untouched
--   d4  only setlist.fm knows it; nobody logged it
--                                       -> deleted
--   d5  Ticketmaster found it; setlist.fm gave its tour; nobody
--       logged it                       -> kept, loses its tour
--
-- Tours
--   c1  name from setlist.fm, dates from Ticketmaster
--                                       -> "Fontaines D.C. 2025"
--   c2  name typed by a person          -> untouched
--   c3  name from setlist.fm, no dates  -> "Alvvays 2016"
--   c4  everything from setlist.fm, nobody touched it -> deleted
-- ============================================================

BEGIN;

INSERT INTO app_user (id, handle, display_name, home_city) VALUES
  ('f0000000-0000-4000-8000-000000000001', 'saira',  'Saira',    'New York, NY'),
  ('f0000000-0000-4000-8000-000000000002', 'mutual', 'A Mutual', 'New York, NY');

INSERT INTO follow (follower_id, followee_id) VALUES
  ('f0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000002'),
  ('f0000000-0000-4000-8000-000000000002', 'f0000000-0000-4000-8000-000000000001');

-- ---------------------------------------------------------------
-- artists
-- a1-a4 are known to MusicBrainz. a5 is known only to setlist.fm
-- and only played d4, so it should go when d4 goes.
-- ---------------------------------------------------------------

INSERT INTO artist (id, name) VALUES
  ('a0000000-0000-4000-8000-000000000001', 'Fontaines D.C.'),
  ('a0000000-0000-4000-8000-000000000002', 'black midi'),
  ('a0000000-0000-4000-8000-000000000003', 'Alvvays'),
  ('a0000000-0000-4000-8000-000000000004', 'Wednesday'),
  ('a0000000-0000-4000-8000-000000000005', 'An Opener Nobody Logged');

INSERT INTO external_ref (kind, entity_id, source, source_id) VALUES
  ('artist', 'a0000000-0000-4000-8000-000000000001', 'musicbrainz', 'mb-fontaines'),
  ('artist', 'a0000000-0000-4000-8000-000000000002', 'musicbrainz', 'mb-blackmidi'),
  ('artist', 'a0000000-0000-4000-8000-000000000003', 'musicbrainz', 'mb-alvvays'),
  ('artist', 'a0000000-0000-4000-8000-000000000004', 'musicbrainz', 'mb-wednesday'),
  ('artist', 'a0000000-0000-4000-8000-000000000005', 'setlistfm',   'slfm-artist-opener');

INSERT INTO field_source (kind, entity_id, field, source) VALUES
  ('artist', 'a0000000-0000-4000-8000-000000000001', 'name', 'musicbrainz'),
  ('artist', 'a0000000-0000-4000-8000-000000000002', 'name', 'musicbrainz'),
  ('artist', 'a0000000-0000-4000-8000-000000000003', 'name', 'musicbrainz'),
  ('artist', 'a0000000-0000-4000-8000-000000000004', 'name', 'musicbrainz'),
  ('artist', 'a0000000-0000-4000-8000-000000000005', 'name', 'setlistfm');

-- ---------------------------------------------------------------
-- venues
-- b2 and b4 are known only to setlist.fm. b2 hosted a show somebody
-- logged, b4 did not.
-- ---------------------------------------------------------------

INSERT INTO venue (id, lat, lng, geohash, city, region, country, timezone) VALUES
  ('b0000000-0000-4000-8000-000000000001', 40.7697, -73.9927, 'dr5ruk', 'New York', 'NY', 'US', 'America/New_York'),
  ('b0000000-0000-4000-8000-000000000002', 40.7318, -73.9890, 'dr5rsq', 'New York', 'NY', 'US', 'America/New_York'),
  ('b0000000-0000-4000-8000-000000000003', 40.7190, -73.9385, 'dr5rtk', 'Brooklyn', 'NY', 'US', 'America/New_York'),
  ('b0000000-0000-4000-8000-000000000004', 40.7370, -73.9550, 'dr5rv1', 'Brooklyn', 'NY', 'US', 'America/New_York');

INSERT INTO venue_name (venue_id, name, valid_from, valid_to) VALUES
  ('b0000000-0000-4000-8000-000000000001', 'Terminal 5',         NULL,         NULL),
  ('b0000000-0000-4000-8000-000000000002', 'Webster Hall',       NULL,         NULL),
  ('b0000000-0000-4000-8000-000000000003', 'The Old Steelworks', '2014-01-01', '2017-03-31'),
  ('b0000000-0000-4000-8000-000000000003', 'Brooklyn Steel',     '2017-04-01', NULL),
  ('b0000000-0000-4000-8000-000000000004', 'A Bar In Greenpoint', NULL,        NULL);

INSERT INTO external_ref (kind, entity_id, source, source_id) VALUES
  ('venue', 'b0000000-0000-4000-8000-000000000001', 'ticketmaster', 'tm-venue-t5'),
  ('venue', 'b0000000-0000-4000-8000-000000000002', 'setlistfm',    'slfm-venue-webster'),
  ('venue', 'b0000000-0000-4000-8000-000000000004', 'setlistfm',    'slfm-venue-bar');

INSERT INTO field_source (kind, entity_id, field, source) VALUES
  ('venue', 'b0000000-0000-4000-8000-000000000001', 'location', 'ticketmaster'),
  ('venue', 'b0000000-0000-4000-8000-000000000002', 'location', 'setlistfm'),
  ('venue', 'b0000000-0000-4000-8000-000000000003', 'location', 'user'),
  ('venue', 'b0000000-0000-4000-8000-000000000004', 'location', 'setlistfm');

-- ---------------------------------------------------------------
-- tours
-- ---------------------------------------------------------------

INSERT INTO tour (id, artist_id, name, start_date, end_date) VALUES
  ('c0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000001',
   'Romance Tour', '2025-04-11', '2025-04-29'),
  ('c0000000-0000-4000-8000-000000000003', 'a0000000-0000-4000-8000-000000000003',
   'Blue Rev Tour', NULL, NULL),
  ('c0000000-0000-4000-8000-000000000004', 'a0000000-0000-4000-8000-000000000004',
   'Rat Saw God Tour', '2023-09-01', NULL);

INSERT INTO tour (id, artist_id, name, start_date, created_by) VALUES
  ('c0000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000002',
   'Hellfire Tour', '2022-10-01', 'f0000000-0000-4000-8000-000000000001');

INSERT INTO external_ref (kind, entity_id, source, source_id) VALUES
  ('tour', 'c0000000-0000-4000-8000-000000000001', 'setlistfm', 'slfm-tour-romance'),
  ('tour', 'c0000000-0000-4000-8000-000000000003', 'setlistfm', 'slfm-tour-bluerev'),
  ('tour', 'c0000000-0000-4000-8000-000000000004', 'setlistfm', 'slfm-tour-ratsawgod');

INSERT INTO field_source (kind, entity_id, field, source) VALUES
  ('tour', 'c0000000-0000-4000-8000-000000000001', 'name',       'setlistfm'),
  ('tour', 'c0000000-0000-4000-8000-000000000001', 'start_date', 'ticketmaster'),
  ('tour', 'c0000000-0000-4000-8000-000000000001', 'end_date',   'ticketmaster'),
  ('tour', 'c0000000-0000-4000-8000-000000000002', 'name',       'user'),
  ('tour', 'c0000000-0000-4000-8000-000000000002', 'start_date', 'user'),
  ('tour', 'c0000000-0000-4000-8000-000000000003', 'name',       'setlistfm'),
  ('tour', 'c0000000-0000-4000-8000-000000000004', 'name',       'setlistfm'),
  ('tour', 'c0000000-0000-4000-8000-000000000004', 'start_date', 'setlistfm');

-- ---------------------------------------------------------------
-- shows
-- ---------------------------------------------------------------

INSERT INTO show (id, venue_id, tour_id, local_date) VALUES
  ('d0000000-0000-4000-8000-000000000001', 'b0000000-0000-4000-8000-000000000001',
   'c0000000-0000-4000-8000-000000000001', '2025-04-19'),
  ('d0000000-0000-4000-8000-000000000002', 'b0000000-0000-4000-8000-000000000002',
   'c0000000-0000-4000-8000-000000000002', '2022-10-11'),
  ('d0000000-0000-4000-8000-000000000003', 'b0000000-0000-4000-8000-000000000003',
   'c0000000-0000-4000-8000-000000000003', '2016-06-04'),
  ('d0000000-0000-4000-8000-000000000004', 'b0000000-0000-4000-8000-000000000004',
   'c0000000-0000-4000-8000-000000000004', '2023-09-15'),
  ('d0000000-0000-4000-8000-000000000005', 'b0000000-0000-4000-8000-000000000001',
   'c0000000-0000-4000-8000-000000000001', '2025-04-20');

INSERT INTO show_artist (show_id, artist_id, billing) VALUES
  ('d0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000001', 'headliner'),
  ('d0000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000002', 'headliner'),
  ('d0000000-0000-4000-8000-000000000003', 'a0000000-0000-4000-8000-000000000003', 'headliner'),
  ('d0000000-0000-4000-8000-000000000004', 'a0000000-0000-4000-8000-000000000004', 'headliner'),
  ('d0000000-0000-4000-8000-000000000004', 'a0000000-0000-4000-8000-000000000005', 'opener'),
  ('d0000000-0000-4000-8000-000000000005', 'a0000000-0000-4000-8000-000000000001', 'headliner');

INSERT INTO external_ref (kind, entity_id, source, source_id) VALUES
  ('show', 'd0000000-0000-4000-8000-000000000001', 'ticketmaster', 'tm-show-t5-0419'),
  ('show', 'd0000000-0000-4000-8000-000000000001', 'setlistfm',    'slfm-show-t5-0419'),
  ('show', 'd0000000-0000-4000-8000-000000000002', 'setlistfm',    'slfm-show-webster'),
  ('show', 'd0000000-0000-4000-8000-000000000004', 'setlistfm',    'slfm-show-bar'),
  ('show', 'd0000000-0000-4000-8000-000000000005', 'ticketmaster', 'tm-show-t5-0420');

INSERT INTO field_source (kind, entity_id, field, source) VALUES
  ('show', 'd0000000-0000-4000-8000-000000000001', 'venue_id',   'ticketmaster'),
  ('show', 'd0000000-0000-4000-8000-000000000001', 'local_date', 'ticketmaster'),
  ('show', 'd0000000-0000-4000-8000-000000000001', 'tour_id',    'setlistfm'),
  ('show', 'd0000000-0000-4000-8000-000000000002', 'venue_id',   'setlistfm'),
  ('show', 'd0000000-0000-4000-8000-000000000002', 'local_date', 'setlistfm'),
  ('show', 'd0000000-0000-4000-8000-000000000002', 'tour_id',    'setlistfm'),
  ('show', 'd0000000-0000-4000-8000-000000000003', 'venue_id',   'user'),
  ('show', 'd0000000-0000-4000-8000-000000000003', 'local_date', 'user'),
  ('show', 'd0000000-0000-4000-8000-000000000003', 'tour_id',    'user'),
  ('show', 'd0000000-0000-4000-8000-000000000004', 'venue_id',   'setlistfm'),
  ('show', 'd0000000-0000-4000-8000-000000000004', 'local_date', 'setlistfm'),
  ('show', 'd0000000-0000-4000-8000-000000000004', 'tour_id',    'setlistfm'),
  ('show', 'd0000000-0000-4000-8000-000000000005', 'venue_id',   'ticketmaster'),
  ('show', 'd0000000-0000-4000-8000-000000000005', 'local_date', 'ticketmaster'),
  ('show', 'd0000000-0000-4000-8000-000000000005', 'tour_id',    'setlistfm');

-- ---------------------------------------------------------------
-- setlists
--   e1  on d1, from setlist.fm          -> deleted
--   e2  on d2, typed in by a person     -> kept
--   e3  on d4, from setlist.fm          -> deleted with its show
-- ---------------------------------------------------------------

INSERT INTO setlist (id, show_id, artist_id, contributed_by) VALUES
  ('e0000000-0000-4000-8000-000000000001', 'd0000000-0000-4000-8000-000000000001',
   'a0000000-0000-4000-8000-000000000001', NULL),
  ('e0000000-0000-4000-8000-000000000002', 'd0000000-0000-4000-8000-000000000002',
   'a0000000-0000-4000-8000-000000000002', 'f0000000-0000-4000-8000-000000000001'),
  ('e0000000-0000-4000-8000-000000000003', 'd0000000-0000-4000-8000-000000000004',
   'a0000000-0000-4000-8000-000000000004', NULL);

INSERT INTO setlist_song (setlist_id, position, title, is_encore) VALUES
  ('e0000000-0000-4000-8000-000000000001', 1, 'Opening Song', false),
  ('e0000000-0000-4000-8000-000000000001', 2, 'Middle Song',  false),
  ('e0000000-0000-4000-8000-000000000001', 3, 'Closing Song', true),
  ('e0000000-0000-4000-8000-000000000002', 1, 'First Loud One',  false),
  ('e0000000-0000-4000-8000-000000000002', 2, 'Second Loud One', false),
  ('e0000000-0000-4000-8000-000000000003', 1, 'Unheard Song', false);

INSERT INTO external_ref (kind, entity_id, source, source_id) VALUES
  ('setlist', 'e0000000-0000-4000-8000-000000000001', 'setlistfm', 'slfm-setlist-t5'),
  ('setlist', 'e0000000-0000-4000-8000-000000000003', 'setlistfm', 'slfm-setlist-bar');

INSERT INTO field_source (kind, entity_id, field, source) VALUES
  ('setlist', 'e0000000-0000-4000-8000-000000000001', 'songs', 'setlistfm'),
  ('setlist', 'e0000000-0000-4000-8000-000000000002', 'songs', 'user'),
  ('setlist', 'e0000000-0000-4000-8000-000000000003', 'songs', 'setlistfm');

-- ---------------------------------------------------------------
-- what people put in: none of it may be lost
-- ---------------------------------------------------------------

INSERT INTO attendance
  (id, user_id, show_id, position, ga_zone, price_amount, price_currency, price_kind, note)
VALUES
  ('99000000-0000-4000-8000-000000000001',
   'f0000000-0000-4000-8000-000000000001', 'd0000000-0000-4000-8000-000000000001',
   'ga_floor', 'barricade', 68.50, 'USD', 'face_value',
   'The closer took the floor apart.'),
  ('99000000-0000-4000-8000-000000000002',
   'f0000000-0000-4000-8000-000000000001', 'd0000000-0000-4000-8000-000000000002',
   'standing', NULL, 45.00, 'USD', 'face_value', NULL),
  ('99000000-0000-4000-8000-000000000003',
   'f0000000-0000-4000-8000-000000000001', 'd0000000-0000-4000-8000-000000000003',
   'ga_floor', 'mid_floor', NULL, NULL, NULL, NULL),
  ('99000000-0000-4000-8000-000000000004',
   'f0000000-0000-4000-8000-000000000002', 'd0000000-0000-4000-8000-000000000001',
   'balcony', NULL, NULL, NULL, NULL, NULL);

-- songs marked on d1, whose setlist is about to be deleted
INSERT INTO attendance_song (attendance_id, title) VALUES
  ('99000000-0000-4000-8000-000000000001', 'Middle Song'),
  ('99000000-0000-4000-8000-000000000001', 'Closing Song');

INSERT INTO review (user_id, tour_id, body, sound, crowd, would_repeat) VALUES
  ('f0000000-0000-4000-8000-000000000001', 'c0000000-0000-4000-8000-000000000001',
   'Tighter than the record.', 4, 5, true),
  ('f0000000-0000-4000-8000-000000000001', 'c0000000-0000-4000-8000-000000000002',
   'Loudest room I have stood in.', 3, 4, true);

-- c2 beat c1, c1 beat c3
INSERT INTO comparison (user_id, tour_a, tour_b, winner) VALUES
  ('f0000000-0000-4000-8000-000000000001',
   'c0000000-0000-4000-8000-000000000002', 'c0000000-0000-4000-8000-000000000001',
   'c0000000-0000-4000-8000-000000000002'),
  ('f0000000-0000-4000-8000-000000000001',
   'c0000000-0000-4000-8000-000000000001', 'c0000000-0000-4000-8000-000000000003',
   'c0000000-0000-4000-8000-000000000001');

INSERT INTO user_tour_rank (user_id, tour_id, position, score) VALUES
  ('f0000000-0000-4000-8000-000000000001', 'c0000000-0000-4000-8000-000000000002', 1, 9.40),
  ('f0000000-0000-4000-8000-000000000001', 'c0000000-0000-4000-8000-000000000001', 2, 8.60),
  ('f0000000-0000-4000-8000-000000000001', 'c0000000-0000-4000-8000-000000000003', 3, 8.10);

COMMIT;
