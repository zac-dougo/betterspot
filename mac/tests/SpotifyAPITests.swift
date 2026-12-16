import Foundation

// Compile with mac/SpotifyAPI.swift alone. Every request is handled in memory.
@main
struct SpotifyAPITests {
    static let song = Track(id: "abc", name: "Song", artists: "A, B", album: "Record", durationMS: 123456)
    static let row = """
        {"type":"track","id":"abc","name":"Song","artists":[{"name":"A"},{"name":"B"}],
         "album":{"name":"Record"},"duration_ms":123456}
        """
    static let list = #"{"id":"p1","name":"Mix","owner":{"id":"user"}}"#

    static func reply(_ request: URLRequest, _ json: String, status: Int = 200,
                      headers: [String: String] = [:]) -> (Data, URLResponse) {
        let url = request.url!
        precondition(url.scheme == "https" && url.host == "api.spotify.com")
        precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer stub")
        return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: status,
                                                httpVersion: nil, headerFields: headers)!)
    }

    static func expectError(_ text: String, _ action: () async throws -> Void) async {
        do {
            try await action()
            fatalError("Expected error containing \(text)")
        } catch {
            precondition(error.localizedDescription.contains(text), error.localizedDescription)
        }
    }

    static func main() async throws {
        try await library()
        try await previewArtwork()
        try await search()
        try await catalog()
        try await writes()
        await failures()
        try await cancellation()
        print("SpotifyAPI tests passed")
    }

    static func library() async throws {
        var pending = [
            ("/v1/me", #"{"id":"user","account_id":"different"}"#),
            ("/v1/me/playlists?limit=50&offset=0", """
                {"items":[null,\(list),{"id":"p2","name":"Other","owner":{"id":"other"}}],"next":null}
                """),
            ("/v1/me/tracks?limit=50&offset=0", """
                {"items":[{"track":null},null],"next":"https://example.invalid/wrong?offset=2"}
                """),
            ("/v1/me/tracks?limit=50&offset=2", """
                {"items":[{"track":\(row)}],"next":null}
                """),
            ("/v1/playlists/p1/items?limit=100&offset=0", """
                {"items":[{"item":\(row)},{"item":null},{"item":{"type":"episode"}},
                  {"is_local":true,"item":\(row)},{"item":\(row)}],"next":null}
                """)
        ]
        let api = SpotifyAPI(token: "stub") { request in
            let (path, data) = pending.removeFirst()
            precondition(request.httpMethod == "GET")
            precondition(request.url!.absoluteString == "https://api.spotify.com" + path)
            return reply(request, data)
        }
        let id = try await api.profileID()
        precondition(id == "user")
        let playlists = try await api.playlists(ownerID: id)
        precondition(playlists == [Playlist(id: "p1", name: "Mix", owned: true),
                                   Playlist(id: "p2", name: "Other", owned: false)])
        let saved = try await api.liked()
        let items = try await api.tracks(playlistID: "p1")
        precondition(saved == [song] && items == [song, song] && pending.isEmpty)
        let restored = try JSONDecoder().decode(Track.self, from: JSONEncoder().encode(song))
        precondition(restored == song && restored.uri == "spotify:track:abc")
        let legacy = try JSONDecoder().decode(Track.self, from: Data(#"{"id":"old","name":"Old","artists":"A","album":"R","durationMS":1}"#.utf8))
        precondition(legacy.credits.isEmpty && legacy.release == nil)
    }

    static func search() async throws {
        let api = SpotifyAPI(token: "stub") { request in
            let url = request.url!
            precondition(url.path == "/v1/search" && url.absoluteString.contains("%2B"))
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
            precondition(query.contains(URLQueryItem(name: "q", value: "café + tea & #1")))
            precondition(query.contains(URLQueryItem(name: "type", value: "track")))
            precondition(query.contains(URLQueryItem(name: "limit", value: "10")))
            return reply(request, """
                {"tracks":{"items":[null,\(row)],"next":"https://api.spotify.com/v1/search?offset=10"}}
                """)
        }
        let blank = try await api.search("  ")
        let results = try await api.search(" café + tea & #1 ")
        precondition(blank.isEmpty && results == [song])
    }

    static func previewArtwork() async throws {
        let image = #"{"url":"https://img.example/300","width":300,"height":300}"#
        let withArt = #"{"type":"track","id":"abc","name":"Song","artists":[{"name":"A"}],"album":{"id":"r1","name":"Record","images":[\#(image)]},"duration_ms":123456}"#
        let noArt = #"{"type":"track","id":"def","name":"Other","artists":[{"name":"B"}],"album":{"id":"r2","name":"No Art","images":[]},"duration_ms":200}"#
        var calls = 0
        let api = SpotifyAPI(token: "stub") { request in
            calls += 1
            precondition(request.httpMethod == "GET" && request.url!.path == "/v1/playlists/p1/items")
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
            precondition(query.contains(URLQueryItem(name: "limit", value: "4")))
            precondition(query.contains(URLQueryItem(name: "offset", value: "0")))
            return reply(request, #"{"items":[{"item":\#(withArt)},{"item":\#(noArt)},{"item":\#(withArt)},{"item":\#(withArt)}],"next":"https://api.spotify.com/v1/playlists/p1/items?offset=4"}"#)
        }
        let art = try await api.playlistArtwork(playlistID: "p1")
        let expected = URL(string: "https://img.example/300")
        precondition(art.count == 4 && art[0] == expected && art[1] == nil && art[2] == expected && art[3] == expected)
        precondition(calls == 1)

        var invalidRequested = false
        let invalid = SpotifyAPI(token: "stub") { request in
            invalidRequested = true
            return reply(request, #"{"items":[],"next":null}"#)
        }
        await expectError("Invalid Spotify playlist ID") { _ = try await invalid.playlistArtwork(playlistID: "bad/id") }
        precondition(!invalidRequested)
    }

    static func writes() async throws {
        var paths = ["/v1/me/playlists", "/v1/playlists/p1/items"]
        let api = SpotifyAPI(token: "stub") { request in
            precondition(request.httpMethod == "POST" && request.url!.path == paths.removeFirst())
            precondition(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! NSDictionary
            if request.url!.path == "/v1/me/playlists" {
                precondition(body == ["name": "Mix", "public": false])
                return reply(request, list, status: 201)
            }
            precondition(body == ["uris": ["spotify:track:abc"]])
            return reply(request, #"{"snapshot_id":"xyz"}"#, status: 201)
        }
        let playlist = try await api.create(name: " Mix ", ownerID: "user")
        precondition(playlist == Playlist(id: "p1", name: "Mix", owned: true))
        try await api.add(song, to: playlist.id)
        precondition(paths.isEmpty)
    }

    static func catalog() async throws {
        let album1 = #"{"id":"release1","name":"Record","images":[{"url":"https://img.example/640","width":640,"height":640},{"url":"https://img.example/300","width":300,"height":300},{"url":"https://img.example/64","width":64,"height":64}]}"#
        let album2 = #"{"id":"release2","name":"Single","images":[]}"#
        var expected = [
            ("/v1/artists/artist1/albums?include_groups=album,single&limit=10&offset=0",
             #"{"items":[null,{"id":null,"name":"No ID","images":[]},\#(album1)],"next":"https://api.spotify.com/v1/artists/artist1/albums?offset=10"}"#),
            ("/v1/artists/artist1/albums?include_groups=album,single&limit=10&offset=10",
             #"{"items":[\#(album2)],"next":null}"#),
            ("/v1/albums/release1/tracks?limit=50&offset=0", """
                {"items":[
                  {"type":"track","id":"first","name":"First","artists":[{"id":"a1","name":"A, B"},{"id":"a2","name":"C"},{"name":"Guest"}],"duration_ms":100},
                  {"type":"track","id":"second","name":"Second","artists":[{"name":"Unknown"}],"duration_ms":200},
                  {"type":"episode","id":"skip","name":"Skip","artists":[],"duration_ms":1}
                ],"next":null}
                """)
        ]
        let api = SpotifyAPI(token: "stub") { request in
            let (path, json) = expected.removeFirst()
            precondition(request.httpMethod == "GET")
            precondition(request.url!.absoluteString == "https://api.spotify.com" + path,
                         request.url!.absoluteString)
            return reply(request, json)
        }
        let albums = try await api.albums(artistID: "artist1")
        let record = Album(id: "release1", name: "Record", artwork: URL(string: "https://img.example/300"))
        precondition(albums == [record, Album(id: "release2", name: "Single", artwork: nil)])
        let tracks = try await api.tracks(album: record)
        precondition(tracks == [
            Track(id: "first", name: "First", artists: "A, B, C, Guest", album: "Record", durationMS: 100,
                  credits: [Artist(id: "a1", name: "A, B"), Artist(id: "a2", name: "C"), Artist(id: "", name: "Guest")], release: record),
            Track(id: "second", name: "Second", artists: "Unknown", album: "Record", durationMS: 200,
                  credits: [], release: record)
        ] && expected.isEmpty)

        var requested = false
        let invalid = SpotifyAPI(token: "stub") { request in
            requested = true
            return reply(request, #"{"items":[],"next":null}"#)
        }
        await expectError("Invalid Spotify artist ID") { _ = try await invalid.albums(artistID: "bad/id") }
        await expectError("Invalid Spotify album ID") { _ = try await invalid.tracks(album: Album(id: "", name: "", artwork: nil)) }
        precondition(!requested)
    }

    static func failures() async {
        for (status, message) in [(401, "Sign in"), (403, "permissions"), (429, "42 seconds"), (400, "Bad item")] {
            let api = SpotifyAPI(token: "stub") { request in
                reply(request, #"{"error":{"message":"Bad item"}}"#, status: status, headers: ["Retry-After": "42"])
            }
            await expectError(message) { try await api.add(song, to: "p1") }
        }
        let api = SpotifyAPI(token: "stub") { request in
            reply(request, #"{"items":[],"next":"https://api.spotify.com/v1/me/tracks?offset=0"}"#)
        }
        await expectError("unexpected data") { _ = try await api.profileID() }
        await expectError("invalid next page") { _ = try await api.liked() }
        await expectError("Invalid Spotify playlist ID") { _ = try await api.tracks(playlistID: "../me") }
        var calls = 0
        let endless = SpotifyAPI(token: "stub") { request in
            calls += 1
            precondition(calls <= 200)
            return reply(request, #"{"items":[],"next":"https://api.spotify.com/v1/me/tracks?offset=\#(calls)"}"#)
        }
        await expectError("200 pages") { _ = try await endless.liked() }
        precondition(calls == 200)
    }

    static func cancellation() async throws {
        let task = Task {
            let api = SpotifyAPI(token: "stub") { request in
                withUnsafeCurrentTask { $0?.cancel() }
                return reply(request, #"{"items":[],"next":null}"#)
            }
            return try await api.liked()
        }
        do {
            _ = try await task.value
            fatalError("Expected cancellation")
        } catch is CancellationError {}
    }
}
