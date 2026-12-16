import Foundation

private final class Storage: RefreshStorage {
    var saved: String?
    var refuseWrites = false
    func read(clientID: String) throws -> String? { saved }
    func save(_ token: String, clientID: String) throws {
        if refuseWrites { throw URLError(.cannotWriteToFile) }
        saved = token
    }
    func remove(clientID: String) throws { saved = nil }
}

@main
struct SpotifyAuthTests {
    static func main() async throws {
        let storage = Storage()
        var replies = [
            (200, #"{"access_token":"first","refresh_token":"r+1&=","expires_in":3600}"#),
            (200, #"{"access_token":"second","expires_in":3600}"#),
            (200, #"{"access_token":"third","refresh_token":"r2","expires_in":3600}"#),
            (503, "{}"),
            (400, #"{"error":"invalid_grant"}"#)
        ]
        let send: (URLRequest) async throws -> (Data, URLResponse) = { request in
            let url = request.url!
            precondition(url.absoluteString == "https://accounts.spotify.com/api/token")
            precondition(request.httpMethod == "POST")
            let body = String(decoding: request.httpBody!, as: UTF8.self)
            if replies.count == 5 {
                precondition(body.contains("grant_type=authorization_code") && body.contains("code_verifier=proof"))
            } else if replies.count >= 3 {
                precondition(body.contains("refresh_token=r%2B1%26%3D"))
            } else {
                precondition(body.contains("refresh_token=r2"))
            }
            let (code, json) = replies.removeFirst()
            return (Data(json.utf8), HTTPURLResponse(url:url, statusCode:code, httpVersion:nil, headerFields:nil)!)
        }
        let auth = SpotifyAuth(storage: storage, send: send)
        let empty = try await auth.authorize(clientID: "fixture")
        precondition(empty == nil)
        let fresh = try await auth.authorize(clientID: "fixture", code:"code", verifier:"proof")
        precondition(fresh?.token == "first" && storage.saved == "r+1&=")
        let newLaunch = SpotifyAuth(storage: storage, send: send)
        let restored = try await newLaunch.authorize(clientID:"fixture")
        precondition(restored?.token == "second" && storage.saved == "r+1&=")
        let renewed = try await newLaunch.authorize(clientID:"fixture")
        precondition(renewed?.token == "third" && storage.saved == "r2")
        do {
            _ = try await newLaunch.authorize(clientID:"fixture")
            fatalError("Expected temporary failure")
        } catch { precondition(storage.saved == "r2") }
        let expired = try await newLaunch.authorize(clientID:"fixture")
        precondition(expired == nil && storage.saved == nil && replies.isEmpty)
        replies = [(200, #"{"access_token":"last","refresh_token":"final","expires_in":3600}"#)]
        storage.saved = "r2"
        storage.refuseWrites = true
        let temporary = try await newLaunch.authorize(clientID: "fixture")
        precondition(temporary?.token == "last" && temporary?.warning != nil)
        try await newLaunch.signOut(clientID:"fixture")
        let signedOut = try await newLaunch.authorize(clientID:"fixture")
        precondition(signedOut == nil && storage.saved == nil)
        print("Spotify sign-in and renewal checks passed")
    }
}
