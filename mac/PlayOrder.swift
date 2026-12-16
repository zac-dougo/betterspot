import Foundation

struct PlayOrder {
    // Spotify receives a small starting batch. The rest stays in the local play order.
    static let batchSize = 100
    private(set) var tracks: [Track] = []
    private(set) var index: Int?
    private var submitted = 0
    private var insertAt = 0

    init(_ tracks: [Track] = []) {
        self.tracks = tracks
    }

    // Keep the played prefix for Previous, but never present it as upcoming.
    var upcoming: [Track] { Array(tracks.dropFirst(index ?? 0)) }
    var current: Track? { index.map { tracks[$0] } }
    var initialURIs: [String] { tracks.prefix(Self.batchSize).map(\.uri) }

    static func make(_ tracks: [Track], from index: Int, shuffled: Bool) -> [Track] {
        guard tracks.indices.contains(index) else { return [] }
        if !shuffled { return Array(tracks[index...]) }
        var seen = Set<String>()
        return tracks.filter { seen.insert($0.id).inserted }.shuffled()
    }

    mutating func started() {
        index = tracks.isEmpty ? nil : 0
        submitted = min(Self.batchSize, tracks.count)
        insertAt = min(1, submitted)
    }

    mutating func observe(_ id: String, restarted: Bool = false) {
        guard let current = index else { return }
        if id == tracks[current].id && !restarted { return }
        let sent = tracks.prefix(submitted)
        let next = sent.dropFirst(current + 1).firstIndex { $0.id == id }
        guard let match = next ?? sent.lastIndex(where: { $0.id == id }) else { return }
        index = match
        insertAt = match < current ? match + 1 : max(match + 1, insertAt)
    }

    // Explicit Spotify queue entries play in insertion order ahead of the original context.
    mutating func enqueue(_ track: Track) {
        guard index != nil else { tracks.append(track); return }
        tracks.insert(track, at: insertAt)
        insertAt += 1
        submitted += 1
    }

    var continuation: Track? {
        guard let index, index + 1 == submitted, submitted < tracks.count else { return nil }
        return tracks[submitted]
    }

    mutating func continued() {
        guard submitted < tracks.count else { return }
        submitted += 1
        insertAt = submitted
    }
}
