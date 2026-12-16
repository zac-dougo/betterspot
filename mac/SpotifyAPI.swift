import Foundation

struct Track: Identifiable, Codable, Hashable {
    let id: String
    let name: String
    let artists: String
    let album: String
    let durationMS: Int
    var credits: [Artist] = []
    var release: Album? = nil
    var uri: String { "spotify:track:\(id)" }

    init(id: String, name: String, artists: String, album: String, durationMS: Int,
         credits: [Artist] = [], release: Album? = nil) {
        self.id = id
        self.name = name
        self.artists = artists
        self.album = album
        self.durationMS = durationMS
        self.credits = credits
        self.release = release
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, artists, album, durationMS, credits, release
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        artists = try values.decode(String.self, forKey: .artists)
        album = try values.decode(String.self, forKey: .album)
        durationMS = try values.decode(Int.self, forKey: .durationMS)
        credits = try values.decodeIfPresent([Artist].self, forKey: .credits) ?? []
        release = try values.decodeIfPresent(Album.self, forKey: .release)
    }
}

struct Artist: Codable, Hashable, Identifiable {
    let id: String
    let name: String
}

struct Album: Codable, Hashable, Identifiable {
    let id: String
    let name: String
    let artwork: URL?
}

struct Playlist: Identifiable, Hashable, Codable {
    let id: String
    let name: String
    let owned: Bool
}

struct SpotifyAPI {
    private let token: String
    private let send: (URLRequest) async throws -> (Data, URLResponse)

    init(token: String, send: @escaping (URLRequest) async throws -> (Data, URLResponse) = {
        try await URLSession.shared.data(for: $0)
    }) {
        self.token = token
        self.send = send
    }

    func profileID() async throws -> String {
        // Playlist owner.id uses the Spotify user ID, distinct from account_id.
        let profile: User = try await read("me")
        return profile.id
    }

    func playlists(ownerID: String) async throws -> [Playlist] {
        try await pages("me/playlists", limit: 50) { (row: PlaylistRow) in
            row.playlist(ownerID: ownerID)
        }
    }

    func liked() async throws -> [Track] {
        try await pages("me/tracks", limit: 50) { (row: Entry) in row.song }
    }

    func tracks(playlistID: String) async throws -> [Track] {
        try await pages(itemsPath(playlistID), limit: 100) { (row: Entry) in row.song }
    }

    /// Fetches one small playlist page for lazy sidebar artwork previews.
    func playlistArtwork(playlistID: String) async throws -> [URL?] {
        let page: Page<Entry> = try await read(itemsPath(playlistID), query: [
            URLQueryItem(name: "limit", value: "4"),
            URLQueryItem(name: "offset", value: "0")
        ])
        return page.items.prefix(4).map { entry in
            guard let track = entry?.song else { return nil }
            return track.release?.artwork
        }
    }

    func albums(artistID: String) async throws -> [Album] {
        let path = try catalogPath(artistID, resource: "artists")
        return try await pages(path + "/albums", limit: 10, query: [
            URLQueryItem(name: "include_groups", value: "album,single")
        ]) { (row: AlbumRow) in row.album(artworkTarget: 300) }
    }

    func tracks(album: Album) async throws -> [Track] {
        let path = try catalogPath(album.id, resource: "albums")
        return try await pages(path + "/tracks", limit: 50) { (row: TrackRow) in
            row.song(release: album)
        }
    }

    func search(_ query: String) async throws -> [Track] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [] }
        guard term.count <= 250 else { throw Failure("Spotify searches can contain up to 250 characters.") }
        // One full Personal-tier page per search keeps interactive requests bounded.
        let result: SearchResult = try await read("search", query: [
            URLQueryItem(name: "q", value: term),
            URLQueryItem(name: "type", value: "track"),
            URLQueryItem(name: "limit", value: "10")
        ])
        return result.tracks.items.compactMap { $0?.song }
    }

    func create(name: String, ownerID: String) async throws -> Playlist {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw Failure("Enter a playlist name.") }
        let body = try JSONSerialization.data(withJSONObject: ["name": title, "public": false])
        let row: PlaylistRow = try await read("me/playlists", body: body)
        return row.playlist(ownerID: ownerID)
    }

    func add(_ track: Track, to playlistID: String) async throws {
        let body = try JSONEncoder().encode(["uris": [track.uri]])
        _ = try await request(itemsPath(playlistID), body: body)
    }

    private func itemsPath(_ id: String) throws -> String {
        guard !id.isEmpty, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else {
            throw Failure("Invalid Spotify playlist ID.")
        }
        return "playlists/\(id)/items"
    }

    private func catalogPath(_ id: String, resource: String) throws -> String {
        guard !id.isEmpty, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else {
            throw Failure("Invalid Spotify \(resource == "artists" ? "artist" : "album") ID.")
        }
        return "\(resource)/\(id)"
    }

    private struct User: Decodable { let id: String }
    private struct PlaylistRow: Decodable {
        let id: String
        let name: String
        let owner: User

        func playlist(ownerID: String) -> Playlist {
            Playlist(id: id, name: name, owned: owner.id == ownerID)
        }
    }

    private struct SearchResult: Decodable { let tracks: Page<TrackRow> }
    private struct Entry: Decodable {
        let is_local: Bool?
        let item: TrackRow?  // Playlist items
        let track: TrackRow? // Saved tracks

        var song: Track? { is_local == true ? nil : (item ?? track)?.song }
    }

    private struct TrackRow: Decodable {
        struct Named: Decodable { let name: String; let id: String? }
        struct Image: Decodable { let url: String; let width: Int?; let height: Int? }
        let type: String?
        let id: String?
        let name: String?
        let artists: [Named]?
        let album: AlbumInfo?
        let duration_ms: Int?
        let is_local: Bool?
        let is_playable: Bool?

        struct AlbumInfo: Decodable {
            let id: String?
            let name: String
            let images: [Image]?

            var release: Album? {
                guard let id, !id.isEmpty else { return nil }
                return Album(id: id, name: name, artwork: SpotifyAPI.artworkURL(images, target: nil))
            }
        }

        var song: Track? { song(release: nil) }

        func song(release suppliedRelease: Album?) -> Track? {
            guard type == nil || type == "track", is_local != true, is_playable != false,
                  let id, !id.isEmpty, let name, let artists, let duration_ms else { return nil }
            let release = suppliedRelease ?? album?.release
            guard let albumName = album?.name ?? suppliedRelease?.name else { return nil }
            let hasArtistIDs = artists.contains { !($0.id ?? "").isEmpty }
            let credits = hasArtistIDs
                ? artists.map { Artist(id: $0.id ?? "", name: $0.name) }
                : []
            return Track(id: id, name: name, artists: artists.map(\.name).joined(separator: ", "),
                         album: albumName, durationMS: duration_ms,
                         credits: credits, release: release)
        }
    }

    private struct AlbumRow: Decodable {
        let id: String?
        let name: String?
        let images: [TrackRow.Image]?

        func album(artworkTarget: Int) -> Album? {
            guard let id, !id.isEmpty, let name else { return nil }
            return Album(id: id, name: name, artwork: SpotifyAPI.artworkURL(images, target: artworkTarget))
        }
    }

    private static func artworkURL(_ images: [TrackRow.Image]?, target: Int?) -> URL? {
        let usable = (images ?? []).compactMap { image -> (URL, Int?)? in
            guard let url = URL(string: image.url), url.scheme == "https" || url.scheme == "http" else { return nil }
            let dimension = [image.width, image.height].compactMap { $0 }.max()
            return (url, dimension)
        }
        guard !usable.isEmpty else { return nil }
        guard let target else {
            return usable.min { ($0.1 ?? Int.max) < ($1.1 ?? Int.max) }?.0
        }
        return usable.min {
            abs(($0.1 ?? target) - target) < abs(($1.1 ?? target) - target)
        }?.0
    }

    private struct Page<Row: Decodable>: Decodable {
        let items: [Row?]
        let next: String?
    }

    private func pages<Row: Decodable, Value>(_ path: String, limit: Int, query extraQuery: [URLQueryItem] = [],
                                               transform: (Row) -> Value?) async throws -> [Value] {
        var values: [Value] = []
        var offset = 0
        for _ in 0..<200 {
            let page: Page<Row> = try await read(path, query: extraQuery + [
                URLQueryItem(name: "limit", value: String(limit)),
                URLQueryItem(name: "offset", value: String(offset))
            ])
            values.append(contentsOf: page.items.compactMap { $0.flatMap(transform) })
            guard let next = page.next else { return values }
            // Keep the token on the original endpoint and advance even past unavailable items.
            guard let raw = URLComponents(string: next)?.queryItems?.first(where: { $0.name == "offset" })?.value,
                  let nextOffset = Int(raw), nextOffset > offset else {
                throw Failure("Spotify returned an invalid next page for \(path).")
            }
            offset = nextOffset
        }
        throw Failure("This Spotify list exceeds Betterspot’s limit of 200 pages.")
    }

    private func read<Result: Decodable>(_ path: String, query: [URLQueryItem] = [],
                                         body: Data? = nil) async throws -> Result {
        let data = try await request(path, query: query, body: body)
        do {
            return try JSONDecoder().decode(Result.self, from: data)
        } catch {
            throw Failure("Spotify returned unexpected data for \(path).")
        }
    }

    private func request(_ path: String, query: [URLQueryItem] = [], body: Data? = nil) async throws -> Data {
        try Task.checkCancellation()
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.spotify.com"
        components.path = "/v1/" + path
        if !query.isEmpty {
            components.queryItems = query
            // Form-style query parsers interpret a literal plus as a space.
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = components.url else { throw Failure("Invalid Spotify request.") }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }

        let result: (Data, URLResponse)
        do {
            result = try await send(request)
        } catch {
            try Task.checkCancellation()
            throw error
        }
        try Task.checkCancellation()
        guard let response = result.1 as? HTTPURLResponse else { throw Failure("Invalid Spotify response.") }
        let status = response.statusCode
        if (200..<300).contains(status) { return result.0 }

        let detail: String
        switch status {
        case 401: detail = "Your session expired. Sign in again."
        case 403: detail = "Access denied. Check your permissions and playlist access."
        case 429:
            if let delay = response.value(forHTTPHeaderField: "Retry-After"), let seconds = Int(delay) {
                detail = "Rate limit reached. Try again in \(seconds) seconds."
            } else {
                detail = "Request limit reached. Try again later."
            }
        default:
            let json = try? JSONSerialization.jsonObject(with: result.0) as? [String: Any]
            let reason = json?["error"] as? [String: Any]
            detail = reason?["message"] as? String ?? HTTPURLResponse.localizedString(forStatusCode: status)
        }
        throw Failure("Spotify (\(status)): \(detail)")
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }
}
