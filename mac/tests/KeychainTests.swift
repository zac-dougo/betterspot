import Foundation

@main
struct KeychainTests {
    static func main() throws {
        let service = "dev.betterspot.player.spotify.tests.\(UUID().uuidString)"
        let keychain = RefreshKeychain(service: service)
        let clientID = "client-\(UUID().uuidString)"
        let otherClientID = "client-\(UUID().uuidString)"
        defer {
            try? keychain.remove(clientID: clientID)
            try? keychain.remove(clientID: otherClientID)
        }

        expect(try keychain.read(clientID: clientID), nil)

        try keychain.save("first-token", clientID: clientID)
        expect(try keychain.read(clientID: clientID), "first-token")

        try keychain.save("updated-token", clientID: clientID)
        expect(try keychain.read(clientID: clientID), "updated-token")

        try keychain.save("other-token", clientID: otherClientID)
        expect(try keychain.read(clientID: otherClientID), "other-token")
        expect(try keychain.read(clientID: clientID), "updated-token")

        try keychain.remove(clientID: clientID)
        expect(try keychain.read(clientID: clientID), nil)
        // Removing a missing item is intentionally safe to repeat.
        try keychain.remove(clientID: clientID)

        print("Keychain tests passed")
    }

    static func expect(_ actual: String?, _ expected: String?) {
        precondition(actual == expected)
    }
}
