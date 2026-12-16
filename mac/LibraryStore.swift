import Foundation

extension LibraryCache {
    // Serialise edits on the disk actor so rapid adds cannot overwrite each other.
    func append(_ track: Track, owner: String, playlist: String) {
        let key = Key.playlist(playlist)
        guard var entry = read([Track].self, owner: owner, key: key),
              !entry.value.contains(where: { $0.id == track.id }) else { return }
        entry.value.append(track)
        // A local edit doesn't validate the rest of the list.
        write(entry.value, owner: owner, key: key, date: entry.date)
    }

    func insert(_ playlist: Playlist, owner: String) {
        if var entry = read([Playlist].self, owner: owner, key: .playlists) {
            entry.value.insert(playlist, at: 0)
            write(entry.value, owner: owner, key: .playlists, date: entry.date)
        }
        write([Track](), owner: owner, key: .playlist(playlist.id))
        remove(owner: owner, key: .playlistArtwork(playlist.id))
    }
}

/// Keep lazy sidebar previews from opening a request for every visible playlist at once.
private actor ArtworkRequestLimit {
    private let maximum = 2
    private var active = 0
    private var waiters: [(UUID, CheckedContinuation<Void, Error>)] = []

    func acquire() async throws {
        if active < maximum {
            active += 1
        } else {
            let id = UUID()
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    waiters.append((id, continuation))
                }
            } onCancel: {
                Task { await self.cancel(id) }
            }
        }
    }

    func release() {
        if waiters.isEmpty {
            active -= 1
        } else {
            waiters.removeFirst().1.resume()
        }
    }

    private func cancel(_ id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.0 == id }) else { return }
        waiters.remove(at: index).1.resume(throwing: CancellationError())
    }
}

/// One per signed-in account. Only in-flight requests live here, never a second library in RAM.
@MainActor
final class LibraryStore {
    private let cache: LibraryCache
    let owner: String
    private var refreshAfter = Date.distantPast
    private var downloads: [LibraryCache.Key: Task<[Track], Error>] = [:]
    private var artworkRevisions: [String: UUID] = [:]
    private let artworkRequestLimit = ArtworkRequestLimit()

    init(cache: LibraryCache, owner: String) {
        self.cache = cache
        self.owner = owner
    }

    func cancel(except active: Set<LibraryCache.Key> = []) {
        for key in downloads.keys where !active.contains(key) {
            downloads.removeValue(forKey: key)?.cancel()
        }
    }

    func forceRefresh() {
        cancel()
        refreshAfter = Date()
    }

    private func fresh(_ date: Date) -> Bool {
        date >= refreshAfter && Date().timeIntervalSince(date) < 300
    }

    func playlists(api: SpotifyAPI, showCached: ([Playlist]) -> Void) async throws -> [Playlist] {
        if let hit = await cache.read([Playlist].self, owner: owner, key: .playlists) {
            try Task.checkCancellation()
            if fresh(hit.date) { return hit.value }
            showCached(hit.value)
        }
        let lists = try await api.playlists(ownerID: owner)
        try Task.checkCancellation()
        await cache.write(lists, owner: owner, key: .playlists)
        return lists
    }

    func tracks(api: SpotifyAPI, playlist: String?, showCached: (([Track]) -> Void)? = nil) async throws -> [Track] {
        let key = playlist.map(LibraryCache.Key.playlist) ?? .liked
        if let hit = await cache.read([Track].self, owner: owner, key: key) {
            try Task.checkCancellation()
            if fresh(hit.date) { return hit.value }
            showCached?(hit.value)
        }
        try Task.checkCancellation()
        // The pinned destination and the open playlist often request the same pages.
        if let pending = downloads[key] { return try await pending.value }
        let task = Task { () throws -> [Track] in
            defer { if !Task.isCancelled { downloads[key] = nil } }
            let result: [Track]
            if let playlist { result = try await api.tracks(playlistID: playlist) }
            else { result = try await api.liked() }
            try Task.checkCancellation()
            await cache.write(result, owner: owner, key: key)
            if let playlist, !Task.isCancelled {
                await cache.write(Array(result.prefix(4)).map { $0.release?.artwork }, owner: owner,
                                  key: .playlistArtwork(playlist))
            }
            try Task.checkCancellation()
            return result
        }
        downloads[key] = task
        return try await task.value
    }

    /// Returns artwork for the first four playlist tracks, preserving order and missing images.
    func artwork(api: SpotifyAPI, playlist: String) async throws -> [URL?] {
        let artworkKey = LibraryCache.Key.playlistArtwork(playlist)
        if let hit = await cache.read([URL?].self, owner: owner, key: artworkKey), fresh(hit.date) {
            try Task.checkCancellation()
            return hit.value
        }

        let trackKey = LibraryCache.Key.playlist(playlist)
        if let hit = await cache.read([Track].self, owner: owner, key: trackKey), fresh(hit.date) {
            try Task.checkCancellation()
            let result = Array(hit.value.prefix(4)).map { $0.release?.artwork }
            await cache.write(result, owner: owner, key: artworkKey, date: hit.date)
            return result
        }

        try Task.checkCancellation()
        let revision = artworkRevisions[playlist] ?? UUID()
        artworkRevisions[playlist] = revision
        let refreshVersion = refreshAfter
        try await artworkRequestLimit.acquire()
        let result: [URL?]
        do {
            try Task.checkCancellation()
            result = try await api.playlistArtwork(playlistID: playlist)
            await artworkRequestLimit.release()
        } catch {
            await artworkRequestLimit.release()
            throw error
        }
        try Task.checkCancellation()
        if artworkRevisions[playlist] == revision, refreshAfter == refreshVersion {
            await cache.write(result, owner: owner, key: artworkKey)
        }
        return result
    }

    func added(_ track: Track, to playlist: String) async {
        // A GET that started before the successful POST must never overwrite that edit.
        downloads.removeValue(forKey: .playlist(playlist))?.cancel()
        artworkRevisions[playlist] = UUID()
        await cache.remove(owner: owner, key: .playlistArtwork(playlist))
        await cache.append(track, owner: owner, playlist: playlist)
    }
}
