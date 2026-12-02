-- =============================================================================
--  Example queries
--
--  Run them all:   sqlite3 -box music.db < queries.sql
--  or paste any one into a SQLite tool (DB Browser for SQLite, TablePlus, ...).
--
--  "You" are the listener 'maya'. Change the username in a query's `me` line
--  to see it for someone else (leo, priya, sam, jun, noor).
--  In an app, replace literals like 'maya' or 'light' with ? parameters.
-- =============================================================================

PRAGMA foreign_keys = ON;


-- =============================================================================
--  A. FINDING SONGS
-- =============================================================================

-- A1. Search everything as you type: artists, songs, albums and public playlists.
--     A name matches if it starts with the term or one of its later words does
--     ('light' finds "Lighthouse Frequencies" and "Kitchen Light"). Names that
--     start with the term come first, then artists, songs, albums, playlists.
WITH term(q) AS (SELECT 'light')
SELECT kind, name, detail
  FROM (
        SELECT 1 AS kind_order, 'artist' AS kind, name, 'Artist' AS detail
          FROM artists
        UNION ALL
        SELECT 2, 'song', title, artists || ' · ' || album
          FROM song_details
        UNION ALL
        SELECT 3, 'album', title, album_type || ' · ' || artists || ' · ' || year
          FROM album_details
        UNION ALL
        SELECT 4, 'playlist', name, 'Playlist · by ' || owner
          FROM playlist_details
         WHERE is_public = 1
       ), term
 WHERE name LIKE q || '%'               -- starts with the term
    OR name LIKE '% ' || q || '%'       -- a later word starts with it
 ORDER BY name NOT LIKE q || '%', kind_order, name
 LIMIT 15;

-- A2. "What's that song that goes ... porch light ...?"  Search the lyrics and
--     show the words around the match.
SELECT d.title,
       d.artists,
       '…' || substr(replace(l.body, char(10), ' / '),
                     max(instr(lower(l.body), 'porch light') - 25, 1), 70) || '…' AS lyric_match
  FROM lyrics l
  JOIN song_details d ON d.song_id = l.song_id
 WHERE l.body LIKE '%porch light%'
 ORDER BY d.title;

-- A3. Half-remembered lyric: two words you're sure of, in any order.
SELECT d.title, d.artists
  FROM lyrics l
  JOIN song_details d ON d.song_id = l.song_id
 WHERE l.body LIKE '%kitchen%'
   AND l.body LIKE '%sweater%';

-- A4. Search songs by title or by who sings them: 'juniper' finds every
--     Juniper Hale song, including "Weightless" where she is only featured.
SELECT d.title, d.artists, d.album
  FROM song_details d
 WHERE d.title   LIKE '%juniper%'
    OR d.artists LIKE '%juniper%'
 ORDER BY d.artists, d.title;

-- A5. Every song in a genre, including its sub-genres (Electronic > House, Ambient).
WITH RECURSIVE tree(id) AS (
        SELECT id FROM genres WHERE name = 'Electronic'
        UNION ALL
        SELECT g.id FROM genres g JOIN tree ON g.parent_id = tree.id
     )
SELECT DISTINCT g.name AS genre, d.title, d.artists, d.duration
  FROM song_genres sg
  JOIN tree          ON tree.id = sg.genre_id
  JOIN genres g      ON g.id = sg.genre_id
  JOIN song_details d ON d.song_id = sg.song_id
 ORDER BY genre, d.artists, d.title;

-- A6. Mood search: upbeat, danceable, happy songs you haven't liked yet.
WITH me AS (SELECT id FROM users WHERE username = 'maya')
SELECT d.title, d.artists, d.energy, d.danceability, d.valence
  FROM song_details d
 WHERE d.energy >= 0.7 AND d.danceability >= 0.7 AND d.valence >= 0.6
   AND d.song_id NOT IN (SELECT song_id FROM liked_songs WHERE user_id = (SELECT id FROM me))
 ORDER BY d.energy + d.danceability + d.valence DESC
 LIMIT 10;

-- A7. Calm instrumentals under 6 minutes, for focusing.
SELECT d.title, d.artists, d.duration, d.energy
  FROM song_details d
 WHERE d.is_instrumental = 1 AND d.energy < 0.4 AND d.duration_ms < 6 * 60 * 1000
 ORDER BY d.energy;


-- =============================================================================
--  B. YOUR FAVORITES
-- =============================================================================

-- B1. Your liked songs, newest first.
WITH me AS (SELECT id FROM users WHERE username = 'maya')
SELECT d.title, d.artists, d.album, d.duration, date(l.liked_at) AS liked_on
  FROM liked_songs l
  JOIN me              ON me.id = l.user_id
  JOIN song_details d  ON d.song_id = l.song_id
 ORDER BY l.liked_at DESC;

-- B2. Your top 10 songs of the last 30 days (only plays of 30 s or more count).
WITH me AS (SELECT id FROM users WHERE username = 'maya')
SELECT d.title,
       d.artists,
       COUNT(*) AS streams,
       CASE WHEN EXISTS (SELECT 1 FROM liked_songs l
                          WHERE l.user_id = st.user_id AND l.song_id = st.song_id)
            THEN '♥' ELSE '' END AS liked
  FROM streams st
  JOIN me             ON me.id = st.user_id
  JOIN song_details d ON d.song_id = st.song_id
 WHERE st.played_at >= datetime('now', '-30 days')
 GROUP BY st.song_id
 ORDER BY streams DESC, MAX(st.played_at) DESC
 LIMIT 10;

-- B3. Your top artists this year, by minutes listened.
WITH me AS (SELECT id FROM users WHERE username = 'maya')
SELECT a.name,
       SUM(st.ms_played) / 60000 AS minutes,
       COUNT(*)                  AS streams,
       COUNT(DISTINCT st.song_id) AS different_songs
  FROM streams st
  JOIN me             ON me.id = st.user_id
  JOIN song_artists sa ON sa.song_id = st.song_id AND sa.role IN ('primary', 'featured')
  JOIN artists a       ON a.id = sa.artist_id
 WHERE st.played_at >= date('now', 'start of year')
 GROUP BY a.id
 ORDER BY minutes DESC
 LIMIT 5;

-- B4. Forgotten favorites: songs you liked but haven't streamed in 90 days.
WITH me AS (SELECT id FROM users WHERE username = 'maya')
SELECT d.title, d.artists, date(MAX(st.played_at)) AS last_streamed
  FROM liked_songs l
  JOIN me             ON me.id = l.user_id
  JOIN song_details d ON d.song_id = l.song_id
  LEFT JOIN streams st ON st.user_id = l.user_id AND st.song_id = l.song_id
 GROUP BY l.song_id
HAVING MAX(st.played_at) IS NULL OR MAX(st.played_at) < datetime('now', '-90 days')
 ORDER BY last_streamed;

-- B5. Recently played, one row per song, with where you played it from.
--     (SQLite takes the bare columns from the row holding MAX(played_at).)
WITH me AS (SELECT id FROM users WHERE username = 'maya')
SELECT d.title, d.artists, MAX(p.played_at) AS played_at, p.context_type AS played_from, p.device
  FROM plays p
  JOIN me             ON me.id = p.user_id
  JOIN song_details d ON d.song_id = p.song_id
 GROUP BY p.song_id
 ORDER BY played_at DESC
 LIMIT 10;

-- B6. Songs you skip most (played 3+ times, mostly for under 30 seconds).
WITH me AS (SELECT id FROM users WHERE username = 'maya')
SELECT d.title, d.artists,
       COUNT(*)                                            AS plays,
       SUM(p.ms_played < 30000)                            AS skips,
       ROUND(100.0 * SUM(p.ms_played < 30000) / COUNT(*)) AS skip_pct
  FROM plays p
  JOIN me             ON me.id = p.user_id
  JOIN song_details d ON d.song_id = p.song_id
 GROUP BY p.song_id
HAVING COUNT(*) >= 3
 ORDER BY skip_pct DESC, plays DESC
 LIMIT 5;

-- B7. Your year in music, Wrapped-style.
WITH me   AS (SELECT id FROM users WHERE username = 'maya'),
     mine AS (SELECT * FROM streams
               WHERE user_id = (SELECT id FROM me)
                 AND played_at >= date('now', 'start of year'))
SELECT (SELECT SUM(ms_played) / 60000 FROM mine)        AS minutes_listened,
       (SELECT COUNT(DISTINCT song_id) FROM mine)       AS songs,
       (SELECT COUNT(DISTINCT sa.artist_id)
          FROM mine JOIN song_artists sa ON sa.song_id = mine.song_id) AS artists,
       (SELECT d.title || ' – ' || d.artists
          FROM mine JOIN song_details d ON d.song_id = mine.song_id
         GROUP BY mine.song_id ORDER BY COUNT(*) DESC LIMIT 1) AS top_song,
       (SELECT g.name
          FROM mine JOIN song_genres sg ON sg.song_id = mine.song_id
                    JOIN genres g ON g.id = sg.genre_id
         GROUP BY g.id ORDER BY COUNT(*) DESC LIMIT 1)         AS top_genre,
       (SELECT device FROM mine GROUP BY device ORDER BY COUNT(*) DESC LIMIT 1) AS top_device;


-- =============================================================================
--  C. DISCOVERY
-- =============================================================================

-- C1. "Listeners who like what you like also like..." (collaborative filtering).
--     Other users are weighted by how many liked songs they share with you.
WITH me         AS (SELECT id FROM users WHERE username = 'maya'),
     my_likes   AS (SELECT song_id FROM liked_songs WHERE user_id = (SELECT id FROM me)),
     neighbours AS (SELECT user_id, COUNT(*) AS shared
                      FROM liked_songs
                     WHERE song_id IN (SELECT song_id FROM my_likes)
                       AND user_id <> (SELECT id FROM me)
                     GROUP BY user_id)
SELECT d.title, d.artists,
       SUM(n.shared) AS score,
       COUNT(*)      AS liked_by_similar_listeners
  FROM neighbours n
  JOIN liked_songs l  ON l.user_id = n.user_id
  JOIN song_details d ON d.song_id = l.song_id
 WHERE l.song_id NOT IN (SELECT song_id FROM my_likes)
 GROUP BY l.song_id
 ORDER BY score DESC, liked_by_similar_listeners DESC
 LIMIT 10;

-- C2. New releases (last 90 days) from artists you follow.
WITH me AS (SELECT id FROM users WHERE username = 'maya')
SELECT ad.title, ad.album_type, ad.artists, ad.release_date, ad.track_count
  FROM album_details ad
 WHERE ad.release_date >= date('now', '-90 days')
   AND EXISTS (SELECT 1
                 FROM album_artists aa
                 JOIN artist_follows f ON f.artist_id = aa.artist_id
                WHERE aa.album_id = ad.album_id
                  AND f.user_id = (SELECT id FROM me))
 ORDER BY ad.release_date DESC;

-- C3. What people you follow played this week that isn't in your liked songs.
WITH me AS (SELECT id FROM users WHERE username = 'maya')
SELECT d.title, d.artists,
       group_concat(DISTINCT u.display_name) AS played_by,
       COUNT(*)                              AS streams
  FROM user_follows f
  JOIN me             ON me.id = f.follower_id
  JOIN streams st     ON st.user_id = f.followee_id
                     AND st.played_at >= datetime('now', '-7 days')
  JOIN users u        ON u.id = f.followee_id
  JOIN song_details d ON d.song_id = st.song_id
 WHERE st.song_id NOT IN (SELECT song_id FROM liked_songs WHERE user_id = me.id)
 GROUP BY st.song_id
 ORDER BY streams DESC
 LIMIT 10;

-- C4. Trending: most streamed across everyone this week, compared with last week.
SELECT d.title, d.artists,
       SUM(st.played_at >= datetime('now', '-7 days')) AS this_week,
       SUM(st.played_at <  datetime('now', '-7 days')) AS last_week
  FROM streams st
  JOIN song_details d ON d.song_id = st.song_id
 WHERE st.played_at >= datetime('now', '-14 days')
 GROUP BY st.song_id
 ORDER BY this_week DESC, this_week - last_week DESC
 LIMIT 10;


-- =============================================================================
--  D. BROWSING
-- =============================================================================

-- D1. Album page: header, then tracklist.
SELECT title, album_type, artists, year, label, track_count, minutes
  FROM album_details WHERE title = 'Luz de Agosto';

SELECT t.track_number AS "#", d.title, d.artists, d.duration,
       CASE WHEN d.is_explicit = 1 THEN 'E' ELSE '' END AS explicit
  FROM album_tracks t
  JOIN albums al      ON al.id = t.album_id
  JOIN song_details d ON d.song_id = t.song_id
 WHERE al.title = 'Luz de Agosto'
 ORDER BY t.disc_number, t.track_number;

-- D2. Artist page: header stats, popular songs, discography, "appears on".
SELECT name, is_verified, followers, monthly_listeners, total_streams
  FROM artist_stats WHERE name = 'Neon Harbor';

SELECT d.title, d.album, COUNT(st.id) AS streams
  FROM artists a
  JOIN song_artists sa ON sa.artist_id = a.id AND sa.role = 'primary'
  JOIN song_details d  ON d.song_id = sa.song_id
  LEFT JOIN streams st ON st.song_id = sa.song_id
 WHERE a.name = 'Neon Harbor'
 GROUP BY d.song_id
 ORDER BY streams DESC
 LIMIT 5;

SELECT ad.title, ad.album_type, ad.year, ad.track_count
  FROM artists a
  JOIN album_artists aa  ON aa.artist_id = a.id
  JOIN album_details ad  ON ad.album_id = aa.album_id
 WHERE a.name = 'Neon Harbor'
 ORDER BY ad.release_date DESC;

SELECT DISTINCT ad.title, ad.album_type, ad.artists, ad.year     -- compilations & guest spots
  FROM artists a
  JOIN song_artists sa  ON sa.artist_id = a.id
  JOIN album_tracks t   ON t.song_id = sa.song_id
  JOIN album_details ad ON ad.album_id = t.album_id
 WHERE a.name = 'Neon Harbor'
   AND ad.album_id NOT IN (SELECT album_id FROM album_artists WHERE artist_id = a.id);

-- D3. Playlist page: header, then songs in order with who added them.
SELECT name, owner, is_collaborative, song_count, minutes, followers
  FROM playlist_details WHERE name = 'Road Trip 2026';

SELECT ps.position AS "#", d.title, d.artists, d.duration,
       u.display_name AS added_by, date(ps.added_at) AS added_on
  FROM playlists p
  JOIN playlist_songs ps ON ps.playlist_id = p.id
  JOIN song_details d    ON d.song_id = ps.song_id
  LEFT JOIN users u      ON u.id = ps.added_by
 WHERE p.name = 'Road Trip 2026'
 ORDER BY ps.position;

-- D4. Every release a song appears on (the same recording, not a live version).
SELECT s.title AS song, ad.title AS release, ad.album_type, ad.artists, ad.release_date, t.track_number
  FROM songs s
  JOIN album_tracks t   ON t.song_id = s.id
  JOIN album_details ad ON ad.album_id = t.album_id
 WHERE s.title = 'Sodium Lights'
 ORDER BY ad.release_date;


-- =============================================================================
--  E. CHANGING DATA
--  Wrapped in a transaction that is rolled back at the end, so running this
--  file leaves the sample data unchanged. Drop BEGIN/ROLLBACK to keep changes.
-- =============================================================================

BEGIN;

-- E1. Like a song (doing it twice is harmless).
INSERT INTO liked_songs (user_id, song_id)
SELECT u.id, s.id FROM users u, songs s
 WHERE u.username = 'maya' AND s.title = 'Tokyo Glide'
    ON CONFLICT DO NOTHING;

-- E2. Unlike a song.
DELETE FROM liked_songs
 WHERE user_id = (SELECT id FROM users WHERE username = 'maya')
   AND song_id = (SELECT id FROM songs WHERE title = 'Tokyo Glide');

-- E3. Create a playlist and add songs. Leaving position NULL appends to the end.
INSERT INTO playlists (owner_id, name, description, is_public)
SELECT id, 'Sunday Reset', 'Soft songs for a slow morning.', 0
  FROM users WHERE username = 'maya';

INSERT INTO playlist_songs (playlist_id, song_id, added_by)
SELECT p.id, s.id, p.owner_id
  FROM playlists p
  JOIN songs s ON s.title IN ('Kitchen Light', 'Small Hours', 'Soft Landing', 'Fjordlight')
 WHERE p.name = 'Sunday Reset'
 ORDER BY s.title;

-- Giving a position inserts there and shifts the rest down.
INSERT INTO playlist_songs (playlist_id, song_id, position, added_by)
SELECT p.id, s.id, 1, p.owner_id
  FROM playlists p, songs s
 WHERE p.name = 'Sunday Reset' AND s.title = 'Late Checkout';

-- E4. Move the song at position 5 up to position 2 (positions 2–4 shift down).
UPDATE playlist_songs
   SET position = CASE WHEN position = 5 THEN 2 ELSE position + 1 END
 WHERE playlist_id = (SELECT id FROM playlists WHERE name = 'Sunday Reset')
   AND position BETWEEN 2 AND 5;

-- E5. Remove the song at position 3; later songs move up to close the gap.
DELETE FROM playlist_songs
 WHERE playlist_id = (SELECT id FROM playlists WHERE name = 'Sunday Reset')
   AND position = 3;

SELECT ps.position AS "#", s.title
  FROM playlist_songs ps JOIN songs s ON s.id = ps.song_id
 WHERE ps.playlist_id = (SELECT id FROM playlists WHERE name = 'Sunday Reset')
 ORDER BY ps.position;

-- Only the owner, or a collaborator on a collaborative playlist, may add songs.
-- This one fails with "This user cannot edit that playlist ...":
--   INSERT INTO playlist_songs (playlist_id, song_id, added_by)
--   SELECT p.id, 1, (SELECT id FROM users WHERE username = 'leo')
--     FROM playlists p WHERE p.name = 'Sunday Reset';

-- E6. Log a play (the app would do this when playback stops or the track changes).
INSERT INTO plays (user_id, song_id, ms_played, context_type, context_id, device)
SELECT u.id, s.id, s.duration_ms, 'playlist',
       (SELECT id FROM playlists WHERE name = 'Sunday Reset'), 'phone'
  FROM users u, songs s
 WHERE u.username = 'maya' AND s.title = 'Kitchen Light';

-- E7. Add one of your own favorites to the catalog. Search reads the tables
--     directly, so it shows up right away.
INSERT INTO artists (name, country) VALUES ('The Midnight Gardeners', 'FR');
INSERT INTO albums (title, album_type, release_date) VALUES ('Greenhouse', 'album', '2026-03-20');
INSERT INTO album_artists (album_id, artist_id)
VALUES ((SELECT id FROM albums  WHERE title = 'Greenhouse'),
        (SELECT id FROM artists WHERE name  = 'The Midnight Gardeners'));
INSERT INTO songs (title, duration_ms) VALUES ('Moonflower', 228000);
INSERT INTO album_tracks (album_id, song_id, track_number)
VALUES ((SELECT id FROM albums WHERE title = 'Greenhouse'),
        (SELECT id FROM songs  WHERE title = 'Moonflower'), 1);
INSERT INTO song_artists (song_id, artist_id)
VALUES ((SELECT id FROM songs   WHERE title = 'Moonflower'),
        (SELECT id FROM artists WHERE name  = 'The Midnight Gardeners'));

SELECT d.title, d.artists, d.album, d.duration
  FROM song_details d
 WHERE d.artists LIKE '%garden%';

ROLLBACK;
