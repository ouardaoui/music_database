-- In this SQL file, write (and comment!) the schema of your database, including the CREATE TABLE, CREATE INDEX, CREATE VIEW, etc. statements that compose it
-- =============================================================================
--  Music streaming database (à la Spotify / Apple Music)
--  Dialect: SQLite 3.24+, built-in features only (no extensions, no FTS)
--
--  Load with:   sqlite3 music.db < schema.sql
--  Always run:  PRAGMA foreign_keys = ON;   (SQLite enables it per connection)
--
--  Sections
--    1. Catalog ............ artists, labels, albums, songs, genres, lyrics
--    2. Listeners .......... users and their social graph
--    3. Library ............ liked songs, saved albums, followed artists/playlists
--    4. Playlists .......... playlists, ordered entries, collaborators
--    5. Listening history .. every play, with how long it was played
--    6. Views .............. ready-made shapes for apps and reports
--
--  Search uses plain LIKE. Names and titles are declared COLLATE NOCASE and
--  indexed, so a "starts with" search ('neon%') can use the index.
-- =============================================================================

PRAGMA foreign_keys = ON;

-- =============================================================================
-- 1. CATALOG
-- =============================================================================

CREATE TABLE artists (
    id            INTEGER PRIMARY KEY,
    name          TEXT    NOT NULL COLLATE NOCASE,
    bio           TEXT,
    country       TEXT    CHECK (country GLOB '[A-Z][A-Z]'),        -- ISO 3166-1 alpha-2
    formed_year   INTEGER CHECK (formed_year BETWEEN 1800 AND 2100),
    is_verified   INTEGER NOT NULL DEFAULT 0 CHECK (is_verified IN (0, 1)),
    image_url     TEXT
);

CREATE TABLE labels (
    id    INTEGER PRIMARY KEY,
    name  TEXT NOT NULL UNIQUE
);

-- A release: album, EP, single, compilation or live record.
CREATE TABLE albums (
    id            INTEGER PRIMARY KEY,
    title         TEXT    NOT NULL COLLATE NOCASE,
    album_type    TEXT    NOT NULL DEFAULT 'album'
                          CHECK (album_type IN ('album', 'ep', 'single', 'compilation', 'live')),
    release_date  TEXT    NOT NULL CHECK (date(release_date) IS release_date),   -- YYYY-MM-DD
    label_id      INTEGER REFERENCES labels(id) ON DELETE SET NULL,
    cover_url     TEXT,
    upc           TEXT    UNIQUE
);

-- Who a release is credited to. Compilations may have no rows ("Various Artists").
CREATE TABLE album_artists (
    album_id       INTEGER NOT NULL REFERENCES albums(id)  ON DELETE CASCADE,
    artist_id      INTEGER NOT NULL REFERENCES artists(id) ON DELETE CASCADE,
    billing_order  INTEGER NOT NULL DEFAULT 1 CHECK (billing_order >= 1),
    PRIMARY KEY (album_id, artist_id)
);

-- A song is one recording. It can appear on several releases (the single, the
-- album, a compilation) through album_tracks, so likes and play counts follow
-- the song rather than being split across releases.
CREATE TABLE songs (
    id            INTEGER PRIMARY KEY,
    title         TEXT    NOT NULL COLLATE NOCASE,
    duration_ms   INTEGER NOT NULL CHECK (duration_ms > 0),
    is_explicit   INTEGER NOT NULL DEFAULT 0 CHECK (is_explicit IN (0, 1)),
    is_instrumental INTEGER NOT NULL DEFAULT 0 CHECK (is_instrumental IN (0, 1)),
    isrc          TEXT    UNIQUE,                          -- International Standard Recording Code
    -- Audio features (0.0–1.0), used for mood-based discovery
    tempo_bpm     REAL    CHECK (tempo_bpm > 0),
    energy        REAL    CHECK (energy       BETWEEN 0 AND 1),
    danceability  REAL    CHECK (danceability BETWEEN 0 AND 1),
    valence       REAL    CHECK (valence      BETWEEN 0 AND 1)   -- musical positivity
);

CREATE TABLE album_tracks (
    album_id      INTEGER NOT NULL REFERENCES albums(id) ON DELETE CASCADE,
    song_id       INTEGER NOT NULL REFERENCES songs(id)  ON DELETE CASCADE,
    disc_number   INTEGER NOT NULL DEFAULT 1 CHECK (disc_number  >= 1),
    track_number  INTEGER NOT NULL           CHECK (track_number >= 1),
    PRIMARY KEY (album_id, disc_number, track_number),
    UNIQUE (album_id, song_id)
);

-- Credits on a song: main artists, featured guests, remixers.
CREATE TABLE song_artists (
    song_id        INTEGER NOT NULL REFERENCES songs(id)   ON DELETE CASCADE,
    artist_id      INTEGER NOT NULL REFERENCES artists(id) ON DELETE CASCADE,
    role           TEXT    NOT NULL DEFAULT 'primary'
                           CHECK (role IN ('primary', 'featured', 'remixer')),
    billing_order  INTEGER NOT NULL DEFAULT 1 CHECK (billing_order >= 1),
    PRIMARY KEY (song_id, artist_id)
);

-- Genres form a tree (e.g. Electronic > House), so a search for a parent
-- genre can include all of its sub-genres.
CREATE TABLE genres (
    id         INTEGER PRIMARY KEY,
    name       TEXT    NOT NULL UNIQUE,
    parent_id  INTEGER REFERENCES genres(id) ON DELETE SET NULL
);

CREATE TABLE artist_genres (
    artist_id  INTEGER NOT NULL REFERENCES artists(id) ON DELETE CASCADE,
    genre_id   INTEGER NOT NULL REFERENCES genres(id)  ON DELETE CASCADE,
    PRIMARY KEY (artist_id, genre_id)
);

CREATE TABLE song_genres (
    song_id   INTEGER NOT NULL REFERENCES songs(id)  ON DELETE CASCADE,
    genre_id  INTEGER NOT NULL REFERENCES genres(id) ON DELETE CASCADE,
    PRIMARY KEY (song_id, genre_id)
);

CREATE TABLE lyrics (
    song_id   INTEGER PRIMARY KEY REFERENCES songs(id) ON DELETE CASCADE,
    body      TEXT    NOT NULL,
    language  TEXT    NOT NULL DEFAULT 'en'                     -- ISO 639-1
);

-- =============================================================================
-- 2. LISTENERS
-- =============================================================================

CREATE TABLE users (
    id            INTEGER PRIMARY KEY,
    username      TEXT NOT NULL UNIQUE COLLATE NOCASE,
    display_name  TEXT NOT NULL,
    email         TEXT NOT NULL UNIQUE COLLATE NOCASE CHECK (email LIKE '%_@_%._%'),
    country       TEXT CHECK (country GLOB '[A-Z][A-Z]'),
    plan          TEXT NOT NULL DEFAULT 'free'
                       CHECK (plan IN ('free', 'premium', 'family', 'student')),
    created_at    TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP CHECK (datetime(created_at) IS created_at)
);

CREATE TABLE user_follows (
    follower_id   INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    followee_id   INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    followed_at   TEXT    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (follower_id, followee_id),
    CHECK (follower_id <> followee_id)
);

-- =============================================================================
-- 3. LIBRARY  (your favorites)
-- =============================================================================

-- "Liked Songs" on Spotify, "Favorite Songs" / ♥ on Apple Music.
CREATE TABLE liked_songs (
    user_id   INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    song_id   INTEGER NOT NULL REFERENCES songs(id) ON DELETE CASCADE,
    liked_at  TEXT    NOT NULL DEFAULT CURRENT_TIMESTAMP CHECK (datetime(liked_at) IS liked_at),
    PRIMARY KEY (user_id, song_id)
);

CREATE TABLE saved_albums (
    user_id   INTEGER NOT NULL REFERENCES users(id)  ON DELETE CASCADE,
    album_id  INTEGER NOT NULL REFERENCES albums(id) ON DELETE CASCADE,
    saved_at  TEXT    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (user_id, album_id)
);

CREATE TABLE artist_follows (
    user_id      INTEGER NOT NULL REFERENCES users(id)   ON DELETE CASCADE,
    artist_id    INTEGER NOT NULL REFERENCES artists(id) ON DELETE CASCADE,
    followed_at  TEXT    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (user_id, artist_id)
);

-- =============================================================================
-- 4. PLAYLISTS
-- =============================================================================

CREATE TABLE playlists (
    id                INTEGER PRIMARY KEY,
    owner_id          INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    name              TEXT    NOT NULL COLLATE NOCASE,
    description       TEXT,
    is_public         INTEGER NOT NULL DEFAULT 1 CHECK (is_public        IN (0, 1)),
    is_collaborative  INTEGER NOT NULL DEFAULT 0 CHECK (is_collaborative IN (0, 1)),
    created_at        TEXT    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at        TEXT    NOT NULL DEFAULT CURRENT_TIMESTAMP
);

-- Users (besides the owner) allowed to edit a collaborative playlist.
CREATE TABLE playlist_collaborators (
    playlist_id  INTEGER NOT NULL REFERENCES playlists(id) ON DELETE CASCADE,
    user_id      INTEGER NOT NULL REFERENCES users(id)     ON DELETE CASCADE,
    PRIMARY KEY (playlist_id, user_id)
);

-- One row per entry. It has its own id because the same song may appear twice.
-- Leave position NULL to append; give a position to insert there (others shift).
CREATE TABLE playlist_songs (
    id           INTEGER PRIMARY KEY,
    playlist_id  INTEGER NOT NULL REFERENCES playlists(id) ON DELETE CASCADE,
    song_id      INTEGER NOT NULL REFERENCES songs(id)     ON DELETE CASCADE,
    position     INTEGER CHECK (position >= 1),
    added_by     INTEGER REFERENCES users(id) ON DELETE SET NULL,
    added_at     TEXT    NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE playlist_follows (
    user_id      INTEGER NOT NULL REFERENCES users(id)     ON DELETE CASCADE,
    playlist_id  INTEGER NOT NULL REFERENCES playlists(id) ON DELETE CASCADE,
    followed_at  TEXT    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (user_id, playlist_id)
);

-- =============================================================================
-- 5. LISTENING HISTORY
-- =============================================================================

-- Every time playback starts. ms_played tells a real listen from a skip
-- (the `streams` view counts a play once it passes 30 seconds).
CREATE TABLE plays (
    id            INTEGER PRIMARY KEY,
    user_id       INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    song_id       INTEGER NOT NULL REFERENCES songs(id) ON DELETE CASCADE,
    played_at     TEXT    NOT NULL DEFAULT CURRENT_TIMESTAMP CHECK (datetime(played_at) IS played_at),
    ms_played     INTEGER NOT NULL CHECK (ms_played >= 0),
    -- Where playback started from. context_id points into the matching table.
    context_type  TEXT    CHECK (context_type IN ('album', 'playlist', 'artist', 'liked_songs', 'search', 'radio')),
    context_id    INTEGER,
    device        TEXT    CHECK (device IN ('phone', 'desktop', 'web', 'speaker', 'car', 'tv'))
);

-- =============================================================================
-- INDEXES  (primary keys are indexed automatically)
-- =============================================================================

CREATE INDEX idx_albums_release_date     ON albums(release_date);
CREATE INDEX idx_albums_label            ON albums(label_id);
CREATE INDEX idx_album_artists_artist    ON album_artists(artist_id);
CREATE INDEX idx_album_tracks_song       ON album_tracks(song_id);
CREATE INDEX idx_song_artists_artist     ON song_artists(artist_id, role);
CREATE INDEX idx_genres_parent           ON genres(parent_id);
CREATE INDEX idx_artist_genres_genre     ON artist_genres(genre_id);
CREATE INDEX idx_song_genres_genre       ON song_genres(genre_id);
CREATE INDEX idx_user_follows_followee   ON user_follows(followee_id);
CREATE INDEX idx_liked_songs_song        ON liked_songs(song_id);
CREATE INDEX idx_liked_songs_user_time   ON liked_songs(user_id, liked_at);
CREATE INDEX idx_saved_albums_album      ON saved_albums(album_id);
CREATE INDEX idx_artist_follows_artist   ON artist_follows(artist_id);
CREATE INDEX idx_playlists_owner         ON playlists(owner_id);
CREATE INDEX idx_playlist_songs_order    ON playlist_songs(playlist_id, position);
CREATE INDEX idx_playlist_songs_song     ON playlist_songs(song_id);
CREATE INDEX idx_playlist_follows_pl     ON playlist_follows(playlist_id);
CREATE INDEX idx_plays_user_time         ON plays(user_id, played_at);
CREATE INDEX idx_plays_song_time         ON plays(song_id, played_at);

-- Search by name. LIKE ignores case, so it can only use an index on a NOCASE
-- column (see the table definitions). 'neon%' (starts with) uses these;
-- '%neon%' (contains) still reads every row, which is fine for a catalog this size.
CREATE INDEX idx_artists_name            ON artists(name);
CREATE INDEX idx_albums_title            ON albums(title);
CREATE INDEX idx_songs_title             ON songs(title);
CREATE INDEX idx_playlists_name          ON playlists(name);

-- =============================================================================
-- PLAYLIST TRIGGERS
-- =============================================================================

-- Only the owner (or a collaborator on a collaborative playlist) may add songs.
CREATE TRIGGER playlist_songs_check_editor
BEFORE INSERT ON playlist_songs
WHEN NEW.added_by IS NULL
  OR (NEW.added_by <> (SELECT owner_id FROM playlists WHERE id = NEW.playlist_id)
 AND NOT EXISTS (
        SELECT 1
          FROM playlists p
          JOIN playlist_collaborators c ON c.playlist_id = p.id
         WHERE p.id = NEW.playlist_id
           AND p.is_collaborative = 1
           AND c.user_id = NEW.added_by))
BEGIN
    SELECT RAISE(ABORT, 'This user cannot edit that playlist (set added_by to the owner or a collaborator)');
END;

-- No position (or one past the end): append to the end.
CREATE TRIGGER playlist_songs_append
AFTER INSERT ON playlist_songs
WHEN NEW.position IS NULL
  OR NEW.position >= (SELECT COUNT(*) FROM playlist_songs WHERE playlist_id = NEW.playlist_id)
BEGIN
    UPDATE playlist_songs
       SET position = (SELECT COUNT(*) FROM playlist_songs WHERE playlist_id = NEW.playlist_id)
     WHERE id = NEW.id;
END;

-- A position inside the list: shift the entries at and after it down by one.
CREATE TRIGGER playlist_songs_insert_at
AFTER INSERT ON playlist_songs
WHEN NEW.position IS NOT NULL
 AND NEW.position < (SELECT COUNT(*) FROM playlist_songs WHERE playlist_id = NEW.playlist_id)
BEGIN
    UPDATE playlist_songs
       SET position = position + 1
     WHERE playlist_id = NEW.playlist_id
       AND position >= NEW.position
       AND id <> NEW.id;
END;

-- Removing an entry closes the gap so positions stay 1, 2, 3, ...
CREATE TRIGGER playlist_songs_close_gap
AFTER DELETE ON playlist_songs
BEGIN
    UPDATE playlist_songs
       SET position = position - 1
     WHERE playlist_id = OLD.playlist_id
       AND position > OLD.position;
END;

CREATE TRIGGER playlist_songs_touch_on_insert
AFTER INSERT ON playlist_songs
BEGIN
    UPDATE playlists SET updated_at = CURRENT_TIMESTAMP WHERE id = NEW.playlist_id;
END;

CREATE TRIGGER playlist_songs_touch_on_delete
AFTER DELETE ON playlist_songs
BEGIN
    UPDATE playlists SET updated_at = CURRENT_TIMESTAMP WHERE id = OLD.playlist_id;
END;

-- =============================================================================
-- 6. VIEWS
-- =============================================================================

-- A song as an app would show it: "Artist A, Artist B feat. Artist C",
-- its original release, and a m:ss duration.
CREATE VIEW song_details AS
SELECT s.id                                                    AS song_id,
       s.title,
       COALESCE((SELECT group_concat(name, ', ') FROM (
                    SELECT a.name FROM song_artists sa JOIN artists a ON a.id = sa.artist_id
                     WHERE sa.song_id = s.id AND sa.role = 'primary'
                     ORDER BY sa.billing_order, a.name)), 'Unknown Artist')
       || COALESCE(' feat. ' || (SELECT group_concat(name, ', ') FROM (
                    SELECT a.name FROM song_artists sa JOIN artists a ON a.id = sa.artist_id
                     WHERE sa.song_id = s.id AND sa.role = 'featured'
                     ORDER BY sa.billing_order, a.name)), '')  AS artists,
       orig.id                                                 AS album_id,
       orig.title                                              AS album,
       orig.release_date,
       s.duration_ms,
       printf('%d:%02d', s.duration_ms / 60000,
                         (s.duration_ms / 1000) % 60)          AS duration,
       s.is_explicit,
       s.is_instrumental,
       s.energy, s.danceability, s.valence, s.tempo_bpm
  FROM songs s
  LEFT JOIN albums orig ON orig.id = (
        SELECT al.id FROM album_tracks t JOIN albums al ON al.id = t.album_id
         WHERE t.song_id = s.id
         ORDER BY (al.album_type = 'compilation'), al.release_date, al.id
         LIMIT 1);

-- A release as an app would show it, with track count and runtime.
CREATE VIEW album_details AS
SELECT al.id                                                   AS album_id,
       al.title,
       al.album_type,
       COALESCE((SELECT group_concat(name, ', ') FROM (
                    SELECT a.name FROM album_artists aa JOIN artists a ON a.id = aa.artist_id
                     WHERE aa.album_id = al.id ORDER BY aa.billing_order, a.name)),
                'Various Artists')                             AS artists,
       al.release_date,
       CAST(strftime('%Y', al.release_date) AS INTEGER)        AS year,
       l.name                                                  AS label,
       (SELECT COUNT(*) FROM album_tracks WHERE album_id = al.id) AS track_count,
       (SELECT COALESCE(SUM(s.duration_ms), 0) / 60000
          FROM album_tracks t JOIN songs s ON s.id = t.song_id
         WHERE t.album_id = al.id)                             AS minutes
  FROM albums al
  LEFT JOIN labels l ON l.id = al.label_id;

-- Plays that count as a listen (30 seconds or more). Shorter plays are skips.
CREATE VIEW streams AS
SELECT * FROM plays WHERE ms_played >= 30000;

-- How much each user has listened to each song.
CREATE VIEW user_song_stats AS
SELECT user_id,
       song_id,
       COUNT(*)                       AS play_count,
       SUM(ms_played) / 60000         AS minutes_played,
       MIN(played_at)                 AS first_played,
       MAX(played_at)                 AS last_played
  FROM streams
 GROUP BY user_id, song_id;

-- An artist page header: followers, monthly listeners, all-time streams.
CREATE VIEW artist_stats AS
SELECT a.id                                                    AS artist_id,
       a.name,
       a.is_verified,
       (SELECT COUNT(*) FROM artist_follows f WHERE f.artist_id = a.id) AS followers,
       (SELECT COUNT(DISTINCT st.user_id)
          FROM streams st JOIN song_artists sa ON sa.song_id = st.song_id
         WHERE sa.artist_id = a.id
           AND st.played_at >= datetime('now', '-28 days'))    AS monthly_listeners,
       (SELECT COUNT(*)
          FROM streams st JOIN song_artists sa ON sa.song_id = st.song_id
         WHERE sa.artist_id = a.id)                            AS total_streams
  FROM artists a;

-- A playlist card: owner, song count, runtime, followers.
CREATE VIEW playlist_details AS
SELECT p.id                                                    AS playlist_id,
       p.name,
       u.display_name                                          AS owner,
       p.is_public,
       p.is_collaborative,
       COUNT(ps.id)                                            AS song_count,
       COALESCE(SUM(s.duration_ms), 0) / 60000                 AS minutes,
       (SELECT COUNT(*) FROM playlist_follows f WHERE f.playlist_id = p.id) AS followers,
       p.updated_at
  FROM playlists p
  JOIN users u ON u.id = p.owner_id
  LEFT JOIN playlist_songs ps ON ps.playlist_id = p.id
  LEFT JOIN songs s ON s.id = ps.song_id
 GROUP BY p.id;
