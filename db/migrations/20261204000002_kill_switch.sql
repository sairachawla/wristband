-- migrate:up

-- ============================================================
-- Wristband: the kill switch
--
--   SELECT * FROM kill_source('setlistfm');
--
-- Removes one outside source from the database and leaves the
-- product working. Run it inside a transaction. Running it twice
-- is harmless.
--
-- The rule it applies to every entity:
--
--   Something survives only if someone other than the dead source
--   vouches for it: another source that also knows it, or a person
--   who logged it, reviewed it or typed it in.
--
--   What survives keeps the facts those vouchers stand behind (a
--   show somebody attended keeps its venue and date) and loses the
--   facts only the dead source supplied (a tour name falls back to
--   "Artist 2025").
--
--   What nobody else vouches for is deleted. A show that only the
--   dead source told us about, and that no user ever logged, is
--   that source's data and goes with it.
-- ============================================================

-- True when the dead source is the only thing behind an entity:
-- it supplied fields, no other source supplied any, and no other
-- source's external_ref is left. Call after the dead refs are gone.
CREATE FUNCTION _only_from(k entity_kind, i uuid, dead source_name)
RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT EXISTS (SELECT 1 FROM field_source
                   WHERE kind = k AND entity_id = i AND source = dead)
       AND NOT EXISTS (SELECT 1 FROM field_source
                       WHERE kind = k AND entity_id = i AND source <> dead)
       AND NOT EXISTS (SELECT 1 FROM external_ref
                       WHERE kind = k AND entity_id = i);
$$;

-- True when a person has put something of their own into an entity.
CREATE FUNCTION _user_vouches(k entity_kind, i uuid)
RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT CASE k
    WHEN 'show' THEN
        EXISTS (SELECT 1 FROM attendance WHERE show_id = i)
     OR EXISTS (SELECT 1 FROM setlist
                WHERE show_id = i AND contributed_by IS NOT NULL)
    WHEN 'setlist' THEN
        EXISTS (SELECT 1 FROM setlist
                WHERE id = i AND contributed_by IS NOT NULL)
    WHEN 'tour' THEN
        EXISTS (SELECT 1 FROM tour WHERE id = i AND created_by IS NOT NULL)
     OR EXISTS (SELECT 1 FROM review WHERE tour_id = i)
     OR EXISTS (SELECT 1 FROM comparison WHERE i IN (tour_a, tour_b))
     OR EXISTS (SELECT 1 FROM user_tour_rank WHERE tour_id = i)
     OR EXISTS (SELECT 1 FROM show s JOIN attendance a ON a.show_id = s.id
                WHERE s.tour_id = i)
    WHEN 'venue' THEN
        EXISTS (SELECT 1 FROM show s JOIN attendance a ON a.show_id = s.id
                WHERE s.venue_id = i)
    WHEN 'artist' THEN
        EXISTS (SELECT 1 FROM show_artist sa
                JOIN attendance a ON a.show_id = sa.show_id
                WHERE sa.artist_id = i)
    END;
$$;

CREATE FUNCTION _entity_exists(k entity_kind, i uuid)
RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT CASE k
    WHEN 'artist'  THEN EXISTS (SELECT 1 FROM artist  WHERE id = i)
    WHEN 'venue'   THEN EXISTS (SELECT 1 FROM venue   WHERE id = i)
    WHEN 'tour'    THEN EXISTS (SELECT 1 FROM tour    WHERE id = i)
    WHEN 'show'    THEN EXISTS (SELECT 1 FROM show    WHERE id = i)
    WHEN 'setlist' THEN EXISTS (SELECT 1 FROM setlist WHERE id = i)
    END;
$$;

CREATE FUNCTION kill_source(dead source_name)
RETURNS TABLE (step text, affected bigint)
LANGUAGE plpgsql AS $$
BEGIN
    IF dead IN ('user', 'internal') THEN
        RAISE EXCEPTION '% is not an outside source and cannot be killed', dead;
    END IF;

    -- 1. Forget where the dead source knows our entities.
    DELETE FROM external_ref WHERE source = dead;
    GET DIAGNOSTICS affected = ROW_COUNT;
    step := 'external refs removed'; RETURN NEXT;

    -- 2. Setlists it supplied that no person has touched.
    DELETE FROM setlist s
    WHERE s.contributed_by IS NULL AND _only_from('setlist', s.id, dead);
    GET DIAGNOSTICS affected = ROW_COUNT;
    step := 'setlists deleted'; RETURN NEXT;

    -- 3. Tour assignments it supplied, on shows nobody logged. A show
    --    somebody logged keeps its tour: they picked that night off
    --    that tour's date list, so the link is theirs now.
    UPDATE show sh
    SET tour_id = NULL, tour_leg_id = NULL
    WHERE EXISTS (SELECT 1 FROM field_source f
                  WHERE f.kind = 'show' AND f.entity_id = sh.id
                    AND f.field = 'tour_id' AND f.source = dead)
      AND NOT _user_vouches('show', sh.id);
    GET DIAGNOSTICS affected = ROW_COUNT;
    step := 'tour assignments cleared'; RETURN NEXT;

    DELETE FROM field_source f
    WHERE f.kind = 'show' AND f.field = 'tour_id' AND f.source = dead
      AND NOT _user_vouches('show', f.entity_id);

    -- 4. Shows nobody else vouches for.
    DELETE FROM show sh
    WHERE _only_from('show', sh.id, dead) AND NOT _user_vouches('show', sh.id);
    GET DIAGNOSTICS affected = ROW_COUNT;
    step := 'shows deleted'; RETURN NEXT;

    -- 5. Tours nobody else vouches for and that have no shows left.
    DELETE FROM tour t
    WHERE _only_from('tour', t.id, dead)
      AND NOT _user_vouches('tour', t.id)
      AND NOT EXISTS (SELECT 1 FROM show WHERE tour_id = t.id);
    GET DIAGNOSTICS affected = ROW_COUNT;
    step := 'tours deleted'; RETURN NEXT;

    -- 6. Surviving tours lose the name and dates it supplied. The
    --    name becomes "Artist YYYY", because a tour with no name
    --    breaks every screen that shows one. Every SET expression
    --    reads the row as it was, so the year comes from the old
    --    start date even when that date is being cleared.
    UPDATE tour t
    SET name = CASE WHEN d.name_dead THEN
                   coalesce((SELECT a.name FROM artist a WHERE a.id = t.artist_id),
                            'Unknown artist')
                   || ' ' ||
                   coalesce(to_char(t.start_date, 'YYYY'),
                            to_char((SELECT min(s.local_date) FROM show s
                                     WHERE s.tour_id = t.id), 'YYYY'),
                            'tour')
               ELSE t.name END,
        is_fallback = t.is_fallback OR d.name_dead,
        start_date  = CASE WHEN d.start_dead THEN NULL ELSE t.start_date END,
        end_date    = CASE WHEN d.end_dead   THEN NULL ELSE t.end_date   END
    FROM (SELECT entity_id,
                 bool_or(field = 'name')       AS name_dead,
                 bool_or(field = 'start_date') AS start_dead,
                 bool_or(field = 'end_date')   AS end_dead
          FROM field_source
          WHERE kind = 'tour' AND source = dead
            AND field IN ('name', 'start_date', 'end_date')
          GROUP BY entity_id) d
    WHERE d.entity_id = t.id;
    GET DIAGNOSTICS affected = ROW_COUNT;
    step := 'tours stripped to fallback'; RETURN NEXT;

    DELETE FROM field_source
    WHERE kind = 'tour' AND source = dead
      AND field IN ('name', 'start_date', 'end_date');

    -- 7. Venues and artists nobody else vouches for and nothing uses.
    DELETE FROM venue v
    WHERE _only_from('venue', v.id, dead)
      AND NOT EXISTS (SELECT 1 FROM show WHERE venue_id = v.id);
    GET DIAGNOSTICS affected = ROW_COUNT;
    step := 'venues deleted'; RETURN NEXT;

    DELETE FROM artist a
    WHERE _only_from('artist', a.id, dead)
      AND NOT EXISTS (SELECT 1 FROM show_artist WHERE artist_id = a.id)
      AND NOT EXISTS (SELECT 1 FROM tour        WHERE artist_id = a.id)
      AND NOT EXISTS (SELECT 1 FROM setlist     WHERE artist_id = a.id);
    GET DIAGNOSTICS affected = ROW_COUNT;
    step := 'artists deleted'; RETURN NEXT;

    -- 8. Drop provenance for everything deleted above.
    DELETE FROM field_source f WHERE NOT _entity_exists(f.kind, f.entity_id);
    DELETE FROM external_ref r WHERE NOT _entity_exists(r.kind, r.entity_id);

    -- 9. Whatever the dead source supplied that is still here is kept
    --    on someone else's word. Record whose: the person who logged
    --    it, else another source that knows the entity, else us.
    UPDATE field_source f
    SET source = CASE
            WHEN _user_vouches(f.kind, f.entity_id) THEN 'user'
            ELSE coalesce(
                (SELECT min(r.source::text) FROM external_ref r
                 WHERE r.kind = f.kind AND r.entity_id = f.entity_id),
                'internal')
        END::source_name,
        set_at = now()
    WHERE f.source = dead;
    GET DIAGNOSTICS affected = ROW_COUNT;
    step := 'fields re-attributed'; RETURN NEXT;
END;
$$;

-- migrate:down

DROP FUNCTION kill_source(source_name);
DROP FUNCTION _entity_exists(entity_kind, uuid);
DROP FUNCTION _user_vouches(entity_kind, uuid);
DROP FUNCTION _only_from(entity_kind, uuid, source_name);
