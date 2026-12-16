import Foundation

enum Source: Hashable {
    case liked, search, queue, playlist(Playlist), artist(Artist), album(Album)
    var title: String {
        switch self {
        case .liked: return "Liked Songs"
        case .search: return "Search"
        case .queue: return "Play queue"
        case .playlist(let playlist): return playlist.name
        case .artist(let artist): return artist.name
        case .album(let album): return album.name
        }
    }
}

@MainActor
final class Library: ObservableObject {
    @Published var playlists: [Playlist] = []
    @Published var tracks: [Track] = []
    @Published var albums: [Album] = []
    @Published private(set) var artworkRevision: [String: UUID] = [:]
    @Published var source = Source.liked
    @Published var filter = ""
    // Retain only the current drill-down path, so Back doesn't re-fetch a large library.
    private struct Page {
        let source: Source
        let filter: String
        var tracks: [Track]
        let albums: [Album]
        let needsReload: Bool
    }
    private var history: [Page] = []
    var canGoBack: Bool { !history.isEmpty }
    @Published var query = ""
    @Published var destination: Playlist?
    @Published var playlistPicker: Track?
    @Published var loading = false
    @Published var pinning = false
    @Published var creating = false
    @Published var saved = Set<String>()
    @Published var adding = Set<String>()
    @Published var notice: String?
    @Published var error: String?
    private var api: SpotifyAPI?
    private let cache: LibraryCache
    private var store: LibraryStore?
    private var owner: String { store?.owner ?? "" }
    @Published var updatingTracks = false

    @Published private var refreshing = false
    private var generation = UUID()
    private var browseTask: Task<Void, Never>?
    private var pinTask: Task<Void, Never>?
    private var libraryTask: Task<Void, Never>?
    private var pinKey: String { "destination." + owner }

    init(cache: LibraryCache = LibraryCache()) {
        self.cache = cache
    }

    private func cancelUnusedDownloads() {
        var active = Set<LibraryCache.Key>()
        if source == .liked { active.insert(.liked) }
        if case .playlist(let list) = source { active.insert(.playlist(list.id)) }
        if let destination { active.insert(.playlist(destination.id)) }
        store?.cancel(except: active)
    }

    func reset() {
        generation = UUID()
        browseTask?.cancel()
        pinTask?.cancel()
        libraryTask?.cancel()
        playlists = []; tracks = []; saved = []; adding = []
        albums = []; history = []; filter = ""
        artworkRevision = [:]
        store?.cancel()
        store = nil
        updatingTracks = false
        playlistPicker = nil; destination = nil; source = .liked; query = ""; api = nil
        refreshing = false; loading = false; pinning = false; creating = false; notice = nil; error = nil
    }

    func authorize(_ client: SpotifyAPI) {
        let first = api == nil
        api = client
        if first { refresh(force: false) }
    }

    func refresh(force: Bool = true) {
        guard let api, adding.isEmpty, !creating else { return }
        libraryTask?.cancel()
        history = history.map { Page(source: $0.source, filter: $0.filter, tracks: [], albums: [], needsReload: true) }
        refreshing = true
        if store == nil { loading = true }
        libraryTask = Task {
            defer { if !Task.isCancelled { refreshing = false } }
            do {
                if store == nil {
                    // Never display another account's cache while Spotify identifies this session.
                    let id = try await api.profileID()
                    try Task.checkCancellation()
                    store = LibraryStore(cache: cache, owner: id)
                }
                guard let store else { return }
                if force {
                    store.forceRefresh()
                    if let destination { pin(destination) }
                }
                load(source)
                let lists = try await store.playlists(api: api) { cached in
                    playlists = cached
                }
                try Task.checkCancellation()
                playlists = lists
                if force {
                    let revision = UUID()
                    artworkRevision = Dictionary(lists.map { ($0.id, revision) }, uniquingKeysWith: { first, _ in first })
                }
                let pinned = UserDefaults.standard.string(forKey: pinKey)
                let restored = lists.first { $0.id == pinned && $0.owned }
                if restored != destination { pin(restored) }
            } catch {
                guard !Task.isCancelled else { return }
                if store == nil { loading = false }
                self.error = error.localizedDescription
            }
        }
    }

    func playlistArtwork(_ id: String) async -> [URL?]? {
        guard let store, let api else { return nil }
        // Artwork is optional. A missing or inaccessible cover shouldn't interrupt playback.
        return try? await store.artwork(api: api, playlist: id)
    }

    func visibleTracks(queue: @autoclosure () -> [Track]) -> [Track] {
        let all = source == .queue ? queue() : tracks
        guard !filter.isEmpty else { return all }
        return all.filter {
            $0.name.localizedCaseInsensitiveContains(filter) ||
            $0.artists.localizedCaseInsensitiveContains(filter) ||
            $0.album.localizedCaseInsensitiveContains(filter)
        }
    }

    func browse(_ next: Source) {
        switch next {
        case .artist, .album:
            guard source != next else { return }
            // Keep the original collection plus a small number of recent catalog pages.
            if history.count == 12 { history.remove(at: 1) }
            history.append(Page(source: source, filter: filter, tracks: tracks, albums: albums,
                                needsReload: loading || updatingTracks || error != nil))
        default:
            history.removeAll()
        }
        filter = ""
        load(next)
    }

    func back() {
        guard let page = history.popLast() else { return }
        filter = page.filter
        if page.needsReload { load(page.source); return }
        browseTask?.cancel()
        source = page.source
        cancelUnusedDownloads()
        updatingTracks = false
        tracks = page.tracks
        albums = page.albums
        loading = false
        error = nil
        notice = nil
    }

    private func load(_ next: Source) {
        browseTask?.cancel()
        source = next
        cancelUnusedDownloads()
        updatingTracks = false
        error = nil
        albums = []
        tracks = []
        loading = false
        notice = nil
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let api, next != .queue, next != .search || !term.isEmpty else { return }
        loading = true
        browseTask = Task {
            defer { if !Task.isCancelled { loading = false; updatingTracks = false } }
            do {
                let result: [Track]
                switch next {
                case .liked, .playlist:
                    guard let store else { return }
                    let playlist: String?
                    if case .playlist(let list) = next { playlist = list.id } else { playlist = nil }
                    result = try await store.tracks(api: api, playlist: playlist) { [self] cached in
                        tracks = cached
                        loading = false
                        updatingTracks = true
                    }
                case .search: result = try await api.search(term)
                case .album(let album): result = try await api.tracks(album: album)
                case .artist(let artist):
                    let releases = try await api.albums(artistID: artist.id)
                    try Task.checkCancellation()
                    albums = releases
                    return
                case .queue: return
                }
                try Task.checkCancellation()
                tracks = result
                if case .playlist(let list) = next {
                    artworkRevision[list.id] = UUID()
                    if destination?.id == list.id { saved = Set(result.map(\.id)) }
                }
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    func pin(_ list: Playlist?, empty: Bool = false, addingTrack: Track? = nil) {
        guard let api, let store, adding.isEmpty, list?.owned != false else { return }
        pinTask?.cancel()
        destination = list
        cancelUnusedDownloads()
        saved = []
        pinning = false
        UserDefaults.standard.set(list?.id, forKey: pinKey)
        guard let list, !empty else { return }
        pinning = true
        pinTask = Task {
            defer { if !Task.isCancelled { pinning = false } }
            do {
                let contents = try await store.tracks(api: api, playlist: list.id)
                try Task.checkCancellation()
                saved = Set(contents.map(\.id))
                if let addingTrack {
                    pinning = false
                    if saved.contains(addingTrack.id) {
                        notice = "Already in “\(list.name)”"
                    } else {
                        add(addingTrack)
                    }
                }
            } catch {
                if !Task.isCancelled {
                    destination = nil
                    self.error = "Couldn’t check this playlist for duplicates. " + error.localizedDescription
                }
            }
        }
    }

    func create(_ name: String, addingTrack: Track? = nil) {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let api, canCreate, !title.isEmpty else { return }
        creating = true
        let session = generation
        let account = owner
        Task {
            defer { if generation == session { creating = false } }
            do {
                let new = try await api.create(name: title, ownerID: account)
                await cache.insert(new, owner: account)
                guard generation == session else { return }
                playlists.insert(new, at: 0)
                pin(new, empty: true)
                notice = "Pinned “\(new.name)”"
                if let addingTrack {
                    creating = false
                    add(addingTrack)
                }
            } catch { if generation == session { self.error = error.localizedDescription } }
        }
    }

    var canCreate: Bool { !refreshing && !owner.isEmpty && !creating && adding.isEmpty }

    func add(_ track: Track) {
        guard let api, let store, !creating, !adding.contains(track.id) else { return }
        guard let list = destination else {
            playlistPicker = track
            return
        }
        guard !pinning, !saved.contains(track.id) else { return }
        adding.insert(track.id)
        let session = generation
        Task {
            defer { if generation == session { adding.remove(track.id) } }
            do {
                try await api.add(track, to: list.id)
                await store.added(track, to: list.id)
                guard generation == session else { return }
                saved.insert(track.id)
                if saved.count <= 4 { artworkRevision[list.id] = UUID() }
                for i in history.indices where history[i].source == .playlist(list) {
                    history[i].tracks.append(track)
                }
                if source == .playlist(list), !tracks.contains(where: { $0.id == track.id }) { tracks.append(track) }
                notice = "Added “\(track.name)” to \(list.name)"
            } catch { if generation == session { self.error = error.localizedDescription } }
        }
    }
}
