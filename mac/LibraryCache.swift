import Foundation
import CryptoKit

/// A small disk-only cache for user library responses.
actor LibraryCache {
    enum Key: Hashable {
        case liked
        case playlists
        case playlist(String)
        case playlistArtwork(String)
    }

    private struct Entry<Value: Codable>: Codable {
        let date: Date
        let value: Value
    }

    private let root: URL
    private let lifetime: TimeInterval = 24 * 60 * 60
    private let sizeLimit = 64 * 1024 * 1024

    init(root: URL = FileManager.default
        .urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("dev.betterspot.player", isDirectory: true)
        .appendingPathComponent("library-v1", isDirectory: true)) {
        self.root = root
    }

    func read<T: Codable>(_ type: T.Type, owner: String, key: Key) -> (value: T, date: Date)? {
        let url = fileURL(owner: owner, key: key)
        guard let data = try? Data(contentsOf: url),
              let entry = try? JSONDecoder().decode(Entry<T>.self, from: data) else {
            // A missing or damaged entry should behave like a cache miss.
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        guard (0...lifetime).contains(Date().timeIntervalSince(entry.date)) else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        return (entry.value, entry.date)
    }

    func write<T: Codable>(_ value: T, owner: String, key: Key, date: Date = Date()) {
        let url = fileURL(owner: owner, key: key)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let data = try JSONEncoder().encode(Entry(date: date, value: value))
            try data.write(to: url, options: .atomic)
            prune()
        } catch {
            // Cache writes are best-effort and must not interrupt library loading.
        }
    }

    func remove(owner: String, key: Key) {
        try? FileManager.default.removeItem(at: fileURL(owner: owner, key: key))
    }

    private func fileURL(owner: String, key: Key) -> URL {
        let ownerPath = pathComponent(owner)
        let name: String
        switch key {
        case .liked:
            name = "liked"
        case .playlists:
            name = "playlists"
        case .playlist(let id):
            name = "playlist-" + pathComponent(id)
        case .playlistArtwork(let id):
            name = "playlist-artwork-" + pathComponent(id)
        }
        return root.appendingPathComponent(ownerPath, isDirectory: true)
            .appendingPathComponent(name + ".json", isDirectory: false)
    }

    // Use lowercase hex so case-sensitive Spotify IDs stay distinct on macOS volumes.
    private func pathComponent(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func prune() {
        let manager = FileManager.default
        guard let enumerator = manager.enumerator(at: root,
                                                  includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
                                                  options: [.skipsHiddenFiles]) else { return }
        var files: [(url: URL, size: Int, date: Date)] = []
        for case let url as URL in enumerator where url.pathExtension == "json" {
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { continue }
            let size = values.fileSize ?? 0
            let date = values.contentModificationDate ?? .distantPast
            if Date().timeIntervalSince(date) > lifetime {
                try? manager.removeItem(at: url)
            } else {
                files.append((url, size, date))
            }
        }

        var total = files.reduce(0) { $0 + $1.size }
        for file in files.sorted(by: { $0.date < $1.date }) where total > sizeLimit {
            try? manager.removeItem(at: file.url)
            total -= file.size
        }
    }
}
