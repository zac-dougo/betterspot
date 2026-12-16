<img src="assets/icon.svg" width="64" height="64" alt="">

# Betterspot

A macOS Spotify client focused on building playlists with fewer clicks.
SwiftUI renders the library, queue and controls. A single WKWebView handles
Spotify sign-in and Web Playback SDK audio.

## Run on Mac

Use macOS 13 or later, Swift 5.9 command line tools and Spotify Premium.
The included public client ID requires access to the configured Spotify app.
For a separate app, replace the client ID in [the player](probe/index.html)
and register `http://127.0.0.1:8765/callback` for the Web API and Web Playback SDK.
Never put a client secret into the app.

```sh
bash mac/build.sh
open .build/Betterspot.app
```

Quit any previous build or Node probe before launch. Betterspot serves its
bundled player on loopback port 8765. The app needs neither Node nor the
Spotify desktop client. The local build is ad hoc signed.

Choose **Connect to Spotify** and grant playback, library and playlist access.
Betterspot uses PKCE and saves the Spotify refresh token in your Mac’s
login Keychain. Subsequent launches use it to request a short-lived access
token. Only the short-lived token goes to the web player. The browser probe
does not save credentials. After a local rebuild, macOS may ask for Keychain
access again because the app uses an ad hoc signature.

Choose **Betterspot → Sign Out** or **… → Sign Out** in the sidebar to remove
the saved login and clear the app’s Spotify cookies. If Spotify revokes the
login, connect again. A temporary network failure leaves the saved login intact.
The last destination playlist ID is stored per Spotify user in Mac preferences.

Sidebar icons show album covers from the first four playlist tracks in order.
Only visible rows request previews. Cached tracks supply covers when available,
and a music note fills a missing cover.

## Build a playlist

1. Browse Liked Songs or another playlist. Use **⌘K** to search Spotify and
   press Return for up to ten results. **Search** below the heading filters
   the current list by track, artist or album.
2. Click the circled **+** beside a song or in the player. If nothing is pinned,
   choose an existing playlist or create a new private one. Betterspot adds
   the song and pins your choice for subsequent one-click adds.
3. Click a checkmark to choose another playlist, or use **Add to Playlist…**
   in the song’s context menu. **Pin playlist** changes the destination and
   **⌘N** creates a new empty playlist. **⌘R** refreshes external changes.

Only playlists you own are offered as destinations. There is no undo in this
build. Local files, episodes and unavailable tracks are skipped. Very large
collections stop after 200 pages with an error.

## Library cache

After Spotify identifies the signed-in account, Betterspot reads Liked Songs
and the playlist sidebar from the Mac’s cache directory. A playlist’s tracks
are cached the first time you open or pin it. Creating a playlist or adding
a song updates the local copy after Spotify confirms the change.

Reopening a collection within five minutes skips the download. Older results
stay visible while Betterspot checks Spotify. **⌘R** rechecks the sidebar,
current view and pinned destination, and marks other collections for a refresh
when next opened in this session. Entries expire after 24 hours. The disk
cache is capped at 64 MiB across accounts under
`~/Library/Caches/dev.betterspot.player/library-v1/`. It stores metadata
including cover URLs. Audio and sign-in tokens are excluded.

## Explore artists and albums

Click an artist name to see their albums and singles. Each credited artist
has a separate link when Spotify supplies an ID. Click an album name or a
release in the artist grid to open its track list. Use **⌘[** or the back
arrow to return to the previous view and filter. These pages keep playback
and the pinned destination in place. The now-playing cover opens the album.
A music note appears when artwork is unavailable.

## Listen

Click a track to start there, or choose **Play** or **Shuffle** for the
filtered list. Shuffle removes duplicate Spotify IDs before randomising.
Betterspot keeps the full play order locally. It sends an initial batch to
Spotify and queues further tracks as the player reaches the end of that batch.

**Play queue** starts with the current track and hides played songs. Use
**Previous** to go back. **Add to Queue** (the list with a plus) puts tracks
after the current song, in the order you added them. With playback idle,
build a queue and press the bottom Play button to start it. Selecting a
different track or starting a new shuffle replaces the local play order.

The bottom bar controls shuffle, previous, pause, resume, next, queue,
seek and volume. Press **Space** outside text fields to start, pause or
resume playback.

Click the **B** in the macOS menu bar to see what’s playing, seek, play or
pause, skip tracks or shuffle while Betterspot is hidden or minimised.
Click the arrow to bring the main window forward. If nothing is playing,
Play starts the queue first, then falls back to the visible list if the queue
is empty. Shuffle starts a new order from the visible list, including its filter.

Starting playback may move audio from another Spotify device. If Spotify
returns a 404 when playback starts, Betterspot reconnects this Mac and retries
the same tracks once. If playback still fails, use **Reconnect to Spotify**
or **Copy playback diagnostics** in the sidebar’s ellipsis menu.

## Verify

```sh
bash mac/test.sh
bash mac/memory.sh
```

Tests require Node and Swift. Mocked requests cover playlist writes and library
reads without touching an account. To test 404 recovery in WebKit, quit
Betterspot and run `bash mac/test-recovery.sh`. It uses a local test player
on port 8765 and requires no login. The memory script requires a running app.
It matches WebKit helpers using the app's macOS resource coalition and sums
their physical footprints with the main process. The earlier playback-only
prototype measured 131–133 MiB over 15 seconds on Apple silicon, macOS 27.
That measurement predates the library UI.

For an independent browser check, quit Betterspot, run `node probe/server.mjs`,
and open http://127.0.0.1:8765 in Safari. The browser probe accepts a Spotify
track URI or link and requests playback permissions only. Stop it with Control-C
before launching the Mac app.

## Releases

Push a version tag from an up-to-date `main` to publish a GitHub release.
For example, to release version 1.2.3, run these commands on `main`.

```sh
git tag -a v1.2.3 -m "Betterspot 1.2.3"
git push origin v1.2.3
```

GitHub Actions runs the tests, builds a universal app for Apple silicon and
Intel, verifies the signature and publishes a ZIP and SHA-256 checksum.
Downloads are ad hoc signed and lack Apple notarization, so macOS may block
the first launch. Spotify Premium and access to the configured client ID
are still required.

To test packaging locally without publishing or replacing the development
app, run `bash mac/build.sh v1.2.3`. The ZIP and checksum appear in `.build/`.
