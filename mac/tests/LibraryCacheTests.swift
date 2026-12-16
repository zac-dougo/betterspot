import Foundation

@main
struct LibraryCacheTests {
    private struct Fixture: Codable, Equatable {
        let name: String
        let ids: [String]
    }

    static func main() async {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("betterspot-library-cache-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let cache = LibraryCache(root: root)
        let now = Date()
        let liked = Fixture(name: "Liked", ids: ["one", "two"])
        await cache.write(liked, owner: "user/one", key: .liked, date: now)
        let stored = await cache.read(Fixture.self, owner: "user/one", key: .liked)
        precondition(stored?.value == liked)
        precondition(stored?.date == now)

        // Owner and key paths stay isolated, including identifiers with path syntax.
        let otherOwner = await cache.read(Fixture.self, owner: "user/two", key: .liked)
        precondition(otherOwner == nil)
        let playlist = Fixture(name: "List", ids: ["three"])
        await cache.write(playlist, owner: "user/one", key: .playlist("../list"))
        let storedPlaylist = await cache.read(Fixture.self, owner: "user/one", key: .playlist("../list"))
        precondition(storedPlaylist?.value == playlist)
        let otherPlaylist = await cache.read(Fixture.self, owner: "user/one", key: .playlist("other"))
        precondition(otherPlaylist == nil)

        await cache.write(liked, owner: "user/one", key: .playlists, date: now.addingTimeInterval(-25 * 60 * 60))
        let expired = await cache.read(Fixture.self, owner: "user/one", key: .playlists)
        precondition(expired == nil)

        await cache.remove(owner: "user/one", key: .liked)
        let removed = await cache.read(Fixture.self, owner: "user/one", key: .liked)
        precondition(removed == nil)

        // Invalid JSON is treated as a miss and removed without throwing.
        let damaged = (FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?
            .allObjects as? [URL])!.first { $0.pathExtension == "json" }!
        try? Data("not json".utf8).write(to: damaged)
        let corrupt = await cache.read(Fixture.self, owner: "user/one", key: .playlist("../list"))
        precondition(corrupt == nil)
        precondition(!FileManager.default.fileExists(atPath: damaged.path))

        print("Library cache checks passed")
    }
}
