import Foundation

private actor Requests {
    var writes: [String] = []
    var reads: [String: Int] = [:]
    private var failLiked = false
    func simulateOffline() { failLiked = true }

    func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let url = request.url!
        if request.httpMethod == "GET" {
            reads[url.path, default: 0] += 1
            if url.path == "/v1/me/tracks", failLiked { throw URLError(.notConnectedToInternet) }
        }
        let body: String
        switch (request.httpMethod!, url.path) {
        case ("GET", "/v1/me"): body = #"{"id":"fixture_user"}"#
        case ("GET", "/v1/me/playlists"):
            body = writes.isEmpty ? #"{"items":[]}"# : #"{"items":[{"id":"fresh","name":"New","owner":{"id":"fixture_user"}}]}"#
        case ("GET", "/v1/me/tracks"):
            body = #"{"items":[{"track":{"id":"like1","name":"Liked","artists":[],"album":{"name":"record"},"duration_ms":33}}]}"#
        case ("GET", "/v1/artists/a1/albums"):
            body = #"{"items":[{"id":"r1","name":"Record"}]}"#
        case ("GET", "/v1/albums/r1/tracks"):
            body = #"{"items":[{"id":"t1","name":"Song","artists":[{"id":"a1","name":"Artist"}],"duration_ms":200}]}"#
        case ("GET", "/v1/playlists/preview/items"):
            body = #"{"items":[{"item":{"id":"1","name":"song","artists":[],"album":{"id":"a","name":"record","images":[{"url":"https://img.example/a","width":64}]},"duration_ms":33}}]}"#
        case ("GET", "/v1/playlists/existing/items"):
            body = #"{"items":[{"item":{"id":"1","name":"song","artists":[],"album":{"name":"record"},"duration_ms":33}}]}"#
        case ("POST", "/v1/me/playlists"):
            body = #"{"id":"fresh","name":"New","owner":{"id":"fixture_user"}}"#
        case ("GET", "/v1/playlists/fresh/items"):
            body = #"{"items":[{"item":{"id":"1","name":"Song","artists":[],"album":{"name":"Album"},"duration_ms":100}}]}"#
        case ("POST", "/v1/playlists/fresh/items"):
            writes.append(url.path)
            body = "{}"
        default: fatalError("Unexpected request \(url.path)")
        }
        return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

@main
struct WorkspaceTests {
    @MainActor static func wait(_ done: () -> Bool) async throws {
        for _ in 0..<200 {
            if done() { return }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        fatalError("Timed out")
    }

    @MainActor static func main() async throws {
        let tracks = (0..<125).map { Track(id: String($0), name: "Song", artists: "Artist", album: "Album", durationMS: 100) }
        let single = Array(tracks.prefix(3))
        for _ in 0..<50 {
            let batch = PlayOrder.make(tracks + tracks, from: 0, shuffled: true)
            precondition(batch.count == tracks.count && Set(batch) == Set(tracks))
            precondition(Set(PlayOrder.make(single + single, from: 0, shuffled: true)) == Set(single))
        }
        precondition(PlayOrder.make(tracks, from: 120, shuffled: false) == Array(tracks.suffix(5)))
        precondition(PlayOrder.make([], from: 0, shuffled: true).isEmpty)

        var order = PlayOrder(tracks)
        precondition(order.initialURIs.count == 100)
        order.started()
        order.observe("2")
        precondition(order.upcoming == Array(tracks.dropFirst(2)))
        order.enqueue(tracks[121])
        order.enqueue(tracks[122])
        precondition(order.upcoming.prefix(4).map(\.id) == ["2","121","122","3"])
        order.observe("121")
        precondition(order.upcoming.prefix(3).map(\.id) == ["121","122","3"])
        order.observe("122")
        order.observe("3")
        order.observe("122")
        precondition(order.current == tracks[122])
        order.observe("99")
        for i in 100..<125 {
            precondition(order.continuation == tracks[i])
            order.continued()
            order.observe(String(i))
            precondition(order.upcoming.first == tracks[i])
        }
        precondition(order.upcoming == [tracks[124]] && order.continuation == nil)
        var idle = PlayOrder()
        idle.enqueue(tracks[0])
        idle.enqueue(tracks[1])
        precondition(idle.current == nil && idle.upcoming == Array(tracks.prefix(2)))
        idle.started()
        idle.enqueue(tracks[0])
        idle.observe("0", restarted: true)
        precondition(idle.upcoming.map(\.id) == ["0","1"])

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = LibraryCache(root: root)
        let library = Library(cache: cache)
        let requests = Requests()
        defer { UserDefaults.standard.removeObject(forKey: "destination.fixture_user") }
        library.authorize(SpotifyAPI(token: "fixture", send: { try await requests.send($0) }))
        try await wait { library.canCreate }
        try await wait { !library.loading }
        precondition(library.tracks.first?.id == "like1")
        let preview = await library.playlistArtwork("preview")
        let cachedPreview = await library.playlistArtwork("preview")
        let previewCount = await requests.reads["/v1/playlists/preview/items"]
        let fullList = await cache.read([Track].self, owner: "fixture_user", key: .playlist("preview"))
        precondition(preview == [URL(string: "https://img.example/a")] && cachedPreview == preview)
        precondition(previewCount == 1 && fullList == nil)
        let existing = Playlist(id: "existing", name: "Existing", owned: true)
        library.browse(.playlist(existing))
        library.pin(existing)
        library.add(tracks[1])
        try await wait { !library.pinning && !library.loading }
        let existingPreview = await library.playlistArtwork("existing")
        precondition(existingPreview == [nil])
        let count = await requests.reads["/v1/playlists/existing/items"]
        precondition(count == 1 && library.tracks.first?.id == "1")
        library.browse(.liked)
        try await wait { !library.loading }
        precondition(library.saved == ["1"])
        library.add(tracks[1])
        library.pin(nil)
        library.add(tracks[1])
        precondition(library.playlistPicker == tracks[1], "A plus click without a pinned playlist must open the picker")
        library.playlistPicker = nil
        library.create("New", addingTrack: tracks[1])
        try await wait { library.destination?.id == "fresh" && library.adding.isEmpty }
        precondition(library.saved == ["1"] && library.source == .liked)
        library.pin(nil)
        library.pin(library.playlists.first, addingTrack: tracks[1])
        try await wait { !library.pinning }
        precondition(library.notice == "Already in “New”" && library.saved == ["1"])
        library.add(tracks[1])
        let updatedPreview = await library.playlistArtwork("fresh")
        precondition(updatedPreview == [nil])
        let writes = await requests.writes
        precondition(writes == ["/v1/playlists/fresh/items"] && library.saved == ["1"])
        library.browse(.queue)
        library.filter = "song"
        precondition(library.visibleTracks(queue: single) == single)
        library.filter = "unmatched"
        precondition(library.visibleTracks(queue: single).isEmpty)
        let artist = Artist(id: "a1", name: "Artist")
        library.browse(.artist(artist))
        try await wait { !library.loading }
        precondition(library.canGoBack && library.albums.count == 1 && library.filter.isEmpty)
        let album = library.albums[0]
        library.browse(.album(album))
        try await wait { !library.loading }
        precondition(library.tracks.first?.release == album && library.tracks.first?.credits == [artist])
        precondition(library.destination?.id == "fresh" && library.saved == ["1"])
        library.back()
        precondition(library.source == .artist(artist) && library.albums == [album])
        library.back()
        precondition(library.source == .queue && library.filter == "unmatched" && !library.canGoBack)
        library.browse(.album(album))
        library.back()
        await Task.yield()
        precondition(library.source == .queue && !library.loading && library.tracks.isEmpty)
        library.reset()
        precondition(library.saved.isEmpty && library.destination == nil)
        // Simulate a new launch with a new cache instance and no shared in-memory state.
        let reopened = Library(cache: LibraryCache(root: root))
        let api = SpotifyAPI(token: "next-session", send: { try await requests.send($0) })
        reopened.authorize(api)
        try await wait { reopened.canCreate && !reopened.loading && !reopened.pinning }
        precondition(reopened.playlists.first?.id == "fresh" && reopened.destination?.id == "fresh")
        precondition(reopened.tracks.first?.id == "like1" && reopened.saved == ["1"])
        reopened.browse(.playlist(reopened.playlists[0]))
        try await wait { !reopened.loading }
        precondition(reopened.tracks == [tracks[1]])
        let reads = await requests.reads
        precondition(reads["/v1/me"] == 2 && reads["/v1/me/playlists"] == 1 && reads["/v1/me/tracks"] == 1)
        precondition(reads["/v1/playlists/fresh/items"] == nil)
        reopened.browse(.liked)
        try await wait { !reopened.loading }
        reopened.refresh()
        try await wait { reopened.canCreate && !reopened.loading && !reopened.updatingTracks && !reopened.pinning }
        let forced = await requests.reads
        precondition(forced["/v1/me/playlists"] == 2 && forced["/v1/me/tracks"] == 2)
        precondition(forced["/v1/playlists/fresh/items"] == 1 && reopened.saved == ["1"])
        reopened.pin(nil)
        reopened.pin(reopened.playlists[0], addingTrack: tracks[2])
        try await wait { !reopened.pinning && reopened.adding.isEmpty }
        precondition(reopened.saved == ["1", "2"])
        let updatedWrites = await requests.writes
        precondition(updatedWrites.count == 2)
        reopened.add(tracks[3])
        reopened.add(tracks[3])
        reopened.pin(nil)
        precondition(reopened.destination?.id == "fresh")
        try await wait { reopened.adding.isEmpty }
        let finalWrites = await requests.writes
        precondition(finalWrites.count == 3)
        reopened.reset()

        await cache.write(single, owner: "fixture_user", key: .liked, date: Date().addingTimeInterval(-360))
        await requests.simulateOffline()
        reopened.authorize(api)
        try await wait { reopened.error != nil && !reopened.loading && !reopened.updatingTracks }
        precondition(reopened.tracks == single)
        let staleReads = await requests.reads
        precondition(staleReads["/v1/me/tracks"] == 3)
        reopened.reset()
        print("Workspace, queue and library cache integration checks passed")
    }
}
