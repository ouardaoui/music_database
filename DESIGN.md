# Design Document

ayoub ouardaoui

Video overview: <URL HERE>

## Scope

The database models a music streaming service like Spotify or Apple Music. It stores the music catalog together with what listeners do with it. Users can find songs, keep their favorites, build and share playlists, and see what they and other people listen to.

The following are in scope:

- **Artists**: solo artists and bands, with a short bio, country, year formed and a verified flag.
- **Record labels** that put out releases.
- **Releases**: albums, EPs, singles, compilations and live records.
- **Songs**: individual recordings, with duration, explicit and instrumental flags, an ISRC code and audio features (tempo, energy, danceability, valence).
- **Genres**: organized as a tree (for example Electronic > House).
- **Lyrics** for songs.
- **Listeners**: user accounts, with their subscription plan and who follows whom.
- **A listener's library**: liked songs, saved albums, followed artists and followed playlists.
- **Playlists**: songs kept in order, plus collaborators who can help edit them.
- **Listening history**: every play, including skips, with the device and where playback started (an album, a playlist, search, ...).

The following are out of scope:

- **Audio files and images.** Only metadata is stored. `cover_url` and `image_url` point to files kept somewhere else.
- **Accounts and money**: passwords and login, payments and billing, royalties and ads.
- **Other content**: podcasts, audiobooks and music videos.
- **Extra credits and events**: songwriters, producers and engineers (credits cover performing artists and remixers only), and concerts, tours and merchandise.
- **Licensing**: which songs are available in which country.

## Functional Requirements

A user should be able to:

- **Search** the catalog as they type, by artist name or by song, album or playlist title. They can also find a song from words in its lyrics.
- **Browse** a genre together with all of its sub-genres, and filter songs by mood using audio features. Examples: upbeat and danceable songs, or calm instrumentals under 6 minutes.
- **Build a library**: like and unlike songs, save albums, and follow artists, playlists and other users.
- **Manage playlists**: create one, add songs at the end or at a given position, move songs, remove songs, and invite collaborators to a collaborative playlist.
- **Log plays** and get statistics from them. These include top songs and top artists over a period, recently played songs, most-skipped songs, "forgotten favorites" (liked but not played in 90 days) and a yearly summary in the style of Spotify Wrapped.
- **Discover music**: new releases from followed artists, what friends played this week, trending songs, and "listeners who like what you like also like…".
- **View pages**: an album page with its tracklist, an artist page with followers, monthly listeners and discography, a playlist page, and every release a song appears on.

The following are beyond the scope of what a user can do:

- Stream audio or sign in. Those belong to the application, not the database.
- Fuzzy search, such as ignoring typos or accents or ranking results by relevance. Search uses plain `LIKE`.
- Get recommendations from machine learning. Discovery is limited to what SQL queries over likes and plays can find.
- Rely on the database for every permission. It only checks who may _add_ songs to a playlist. Who may reorder or remove songs, and who may see a private playlist, is up to the application.

## Representation

The schema is written for SQLite and uses only built-in features, with no extensions.

### Entities

#### General choices for types and constraints

- **IDs** are `INTEGER PRIMARY KEY`. In SQLite this is an alias for the row id, so SQLite assigns it automatically and no extra index is needed.
- **Dates and timestamps** are `TEXT` in ISO 8601 format (`YYYY-MM-DD` or `YYYY-MM-DD HH:MM:SS`).
  - SQLite has no date type. ISO strings sort in chronological order and work with `date()`, `datetime()` and `strftime()`.
  - A check like `CHECK (date(release_date) IS release_date)` rejects impossible dates such as `2026-02-30`. For a bad date, `date()` returns `NULL`, and `IS` treats that as a mismatch.
  - A plain `=` would not work here. With `=` the check evaluates to `NULL`, and SQLite lets a `NULL` check pass.
- **True/false values** are `INTEGER` with `CHECK (x IN (0, 1))`, because SQLite has no boolean type.
- **Durations** are whole milliseconds stored as `INTEGER` (`duration_ms`, `ms_played`). This keeps them exact, and the `m:ss` display format is built in a view.
- **Audio features** are `REAL`, with checks that keep energy, danceability and valence between 0 and 1 and tempo above 0.
- **Fixed lists of values** are `TEXT` with `CHECK (... IN (...))`. This covers album type, credit role, subscription plan, play context and device, and it keeps typos like `'singel'` out of the data.
- **Codes**: country codes must be two capital letters (ISO 3166-1 alpha-2), checked with `GLOB '[A-Z][A-Z]'`.
- **Case-insensitive text**:
  - Usernames and emails are `COLLATE NOCASE` and `UNIQUE`, so "Maya" and "maya" cannot both register.
  - Artist names and song, album and playlist titles are also `COLLATE NOCASE`. This makes search ignore case and lets those searches use an index (see Optimizations).
- **Foreign keys** choose what happens when the row they point to is deleted:
  - `ON DELETE CASCADE` where a row means nothing without its parent: tracks, credits, likes, follows, playlist entries and plays.
  - `ON DELETE SET NULL` where the row still makes sense on its own: an album whose label is deleted, a playlist entry whose `added_by` user is deleted, and a genre whose parent genre is deleted.

#### Catalog

- `artists`: `id`, `name`, `bio`, `country`, `formed_year` (1800–2100), `is_verified`, `image_url`. The name is not unique, because different artists can share a name.
- `labels`: `id`, `name` (unique).
- `albums`: one row per release.
  - Columns: `id`, `title`, `album_type` (`album`, `ep`, `single`, `compilation` or `live`), `release_date` (required and must be a valid date), `label_id` (optional), `cover_url`, `upc`.
  - `upc` is the release barcode. It is `UNIQUE` but can be left empty, because not every release has one and SQLite allows several `NULL`s in a unique column.
- `songs`: one row per **recording**, not per track on a release.
  - Columns: `id`, `title`, `duration_ms` (above 0), `is_explicit`, `is_instrumental`, `isrc` (unique recording code), `tempo_bpm`, `energy`, `danceability`, `valence`.
  - The same recording can appear on the single, the album and a compilation, and its likes and plays stay together in one row.
- `album_tracks` places songs on releases: `album_id`, `song_id`, `disc_number`, `track_number`.
  - The primary key `(album_id, disc_number, track_number)` allows only one song per track slot.
  - `UNIQUE (album_id, song_id)` stops the same song from appearing twice on one release.
- `album_artists` records who a release is credited to: `album_id`, `artist_id`, `billing_order`. `billing_order` decides whose name is listed first.
- `song_artists` records who performs on a song: `song_id`, `artist_id`, `role` (`primary`, `featured` or `remixer`), `billing_order`. The primary key `(song_id, artist_id)` gives each artist a single role on a song.
- `genres`: `id`, `name` (unique), and `parent_id`, which points to another genre to form a tree.
- `artist_genres` and `song_genres` link artists and songs to genres.
- `lyrics`: `song_id` (also the primary key), `body`, `language` (ISO 639-1, `'en'` by default).
  - Lyrics have their own table because the text is long and instrumentals have none.
  - Using `song_id` as the primary key allows at most one set of lyrics per song.

#### Listeners and their library

- `users`: `id`, `username`, `display_name`, `email`, `country`, `plan` (`free`, `premium`, `family` or `student`), `created_at`.
  - Usernames and emails must be unique, ignoring case.
  - Emails must roughly look like an email address (`LIKE '%_@_%._%'`).
- `user_follows`: `follower_id`, `followee_id`, `followed_at`. `CHECK (follower_id <> followee_id)` stops users from following themselves.
- `liked_songs`, `saved_albums`, `artist_follows` and `playlist_follows` each store a user, the thing they liked, saved or followed, and when.
  - The primary key is the pair of IDs, so a user cannot like the same song twice.
  - Liking a song again is therefore harmless: the query uses `ON CONFLICT DO NOTHING`.

#### Playlists

- `playlists`: `id`, `owner_id`, `name`, `description`, `is_public`, `is_collaborative`, `created_at`, `updated_at`.
- `playlist_collaborators`: `playlist_id`, `user_id`. These are the users other than the owner who may edit a collaborative playlist.
- `playlist_songs`: `id`, `playlist_id`, `song_id`, `position`, `added_by`, `added_at`.
  - Each entry has its own `id`, because the same song may appear in a playlist more than once.
  - `position` starts at 1 and may be left `NULL` on insert. A trigger then appends the song to the end.

#### Listening history

- `plays`: one row each time playback starts. Columns: `id`, `user_id`, `song_id`, `played_at`, `ms_played`, `context_type`, `context_id`, `device`.
  - `ms_played` separates a real listen from a skip.
  - `context_type` says where playback started (`album`, `playlist`, `artist`, `liked_songs`, `search` or `radio`).
  - `context_id` is the ID of that album, playlist or artist. It is not a foreign key, because it can point to a different table depending on `context_type`.

### Relationships

The entity relationship diagram below shows every table, its columns and its keys. Crow's-foot marks show how many rows can be on each side of a relationship.

![Entity relationship diagram](diagram.png)

- **Artists and releases** are many-to-many through `album_artists`.
  - An artist can have many releases, and a release can be credited to several artists.
  - A release with no credited artist is a compilation and is shown as "Various Artists".
- **Artists and songs** are many-to-many through `song_artists`, with a role for each credit. This covers duets, featured guests and remixes.
- **Releases and songs** are many-to-many through `album_tracks`. A release has many songs, and a song can appear on several releases.
- **Labels and releases** are one-to-many. A label can put out many releases, and a release has zero or one label.
- **Genres** form a tree: each genre has zero or one parent and any number of sub-genres. Genres are many-to-many with artists (`artist_genres`) and with songs (`song_genres`).
- **Songs and lyrics** are one-to-zero-or-one.
- **Users follow other users** many-to-many through `user_follows`, a table that points back to `users` on both sides.
- **Users and their library** are all many-to-many:
  - users and songs through `liked_songs`
  - users and releases through `saved_albums`
  - users and artists through `artist_follows`
  - users and playlists through `playlist_follows`
- **Users and playlists**:
  - Each playlist has exactly one owner, and a user can own many playlists.
  - Users and playlists are also many-to-many as collaborators, through `playlist_collaborators`.
- **Playlists and songs** are many-to-many through `playlist_songs`.
  - Entries are ordered by `position`, and duplicates are allowed.
  - Each entry can also record which user added it.
- **Plays** link users and songs. Each play belongs to exactly one user and one song, and a user or a song can have many plays.

## Optimizations

### Indexes

SQLite indexes primary keys and `UNIQUE` columns automatically. A composite primary key such as `(user_id, song_id)` helps lookups by `user_id`, but not lookups by `song_id` alone. So the schema adds these indexes:

- **The second column of each link table.** Without these, questions like "who liked this song?" or "which releases is this artist on?" would read the whole table:
  - `album_artists(artist_id)`, `album_tracks(song_id)`, `song_artists(artist_id, role)`
  - `artist_genres(genre_id)`, `song_genres(genre_id)`
  - `user_follows(followee_id)`, `liked_songs(song_id)`, `saved_albums(album_id)`, `artist_follows(artist_id)`
  - `playlist_follows(playlist_id)`, `playlist_songs(song_id)`
- **Foreign keys outside a primary key**: `albums(label_id)`, `genres(parent_id)`, `playlists(owner_id)`. They speed up joins, and they also speed up the checks SQLite runs when a parent row is deleted.
- **Two-column indexes for the most common time-based questions**:
  - `plays(user_id, played_at)` for "this user's plays this month"
  - `plays(song_id, played_at)` for "this song's streams this week"
  - `liked_songs(user_id, liked_at)` for liked songs, newest first

  `plays` grows the fastest, and these indexes answer both the filter and the date range from one index.

- **Playlist order**: `playlist_songs(playlist_id, position)`. A playlist can be shown in order without a sort, and the triggers that shift positions use it too.
- **New releases**: `albums(release_date)`.
- **Search**: `artists(name)`, `albums(title)`, `songs(title)`, `playlists(name)`.
  - `LIKE` ignores case, so SQLite can only use an index for it if the column is `COLLATE NOCASE`. That is why those columns are declared that way.
  - A "starts with" search (`LIKE 'light%'`) uses these indexes. A "contains" search (`LIKE '%light%'`) still reads every row.

### Views

- `song_details`: a song as an app shows it.
  - Its artist line, such as "A, B feat. C", with names in billing order.
  - Its original release: the earliest release it appears on, with compilations used only when nothing else exists.
  - Its duration as `m:ss`, and its audio features.
- `album_details`: a release with its artist line ("Various Artists" if no one is credited), year, label, track count and total minutes.
- `streams`: plays of 30 seconds or more, the usual rule for counting a listen. Every ranking is built on it, so skips don't inflate counts.
- `user_song_stats`: for each user and song, the play count, minutes listened, and first and last play.
- `artist_stats`: the header of an artist page, with followers, monthly listeners (distinct listeners in the last 28 days) and total streams.
- `playlist_details`: a playlist card, with owner, song count, total minutes, followers and last update.

The views let queries reuse these formats and rules instead of repeating the same joins and subqueries.

### Triggers

Six triggers keep playlists consistent, so the application doesn't have to:

- A song inserted without a position goes to the end.
- A song inserted at a position pushes the following songs down.
- Deleting a song closes the gap, so positions stay 1, 2, 3, …
- `updated_at` is refreshed whenever songs are added or removed.
- An insert is rejected unless `added_by` is the playlist's owner, or a collaborator on a collaborative playlist.

## Limitations

- **Search is basic.**
  - `LIKE` doesn't ignore accents (`cafe` doesn't find "Café"), and SQLite's case folding only covers English letters.
  - There is no tolerance for typos and no ranking by relevance.
  - Searches by "contains" and lyric searches read every row. That is fine for this catalog but would be slow with millions of songs.
- **Only adding songs to a playlist is protected.**
  - Moving or removing songs, and keeping private playlists private, are left to the application.
  - `updated_at` doesn't change when a playlist is renamed or reordered.
- **Playlist positions depend on triggers, not on a constraint.**
  - There is no `UNIQUE (playlist_id, position)`, because shifting positions would briefly create duplicates and break it.
  - Inserting or deleting near the top of a long playlist rewrites every position after it.
- **`plays.context_id` has no foreign key**, so it can point to a row that was deleted or to the wrong kind of row.
- **Credits are simple.**
  - There are no songwriters or producers.
  - There is no link between a band and its members.
  - There are no aliases, so an artist who also performs under another name ends up as two unrelated rows.
- **Different recordings of the same piece aren't connected.** The studio version, a live version, a remix and covers by other artists are separate songs with nothing tying them together.
- **Genres form a strict tree.** A sub-genre can't belong to two parent genres at once.
- **Dates must be exact.** An old release known only by its year can't be stored without making up a month and day.
- **Lyrics have limits.** Each song has one language and no timestamps, so lyrics can't scroll in sync with the music.
- **Some things aren't represented at all**: availability by country, release windows, and per-user settings such as hiding explicit songs.
- **Statistics are computed from raw plays every time.** At the scale of a real service, the views would need summary tables updated in the background.
