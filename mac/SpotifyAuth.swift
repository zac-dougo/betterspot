import Foundation

protocol RefreshStorage {
    func read(clientID: String) throws -> String?
    func save(_ token: String, clientID: String) throws
    func remove(clientID: String) throws
}

extension RefreshKeychain: RefreshStorage {}

actor SpotifyAuth {
    struct Access {
        let token: String
        let seconds: Int
        let warning: String?
    }

    private struct Response: Decodable {
        let access_token: String
        let expires_in: Int
        let refresh_token: String?
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ description: String) { errorDescription = description }
    }

    private let storage: RefreshStorage
    private let send: (URLRequest) async throws -> (Data, URLResponse)
    private var generation = UUID()
    private var current: (client: String, refresh: String)?

    init(storage: RefreshStorage = RefreshKeychain(),
         send: @escaping (URLRequest) async throws -> (Data, URLResponse) = {
             try await URLSession.shared.data(for: $0)
         }) {
        self.storage = storage
        self.send = send
    }

    func signOut(clientID: String) throws {
        generation = UUID()
        current = nil
        try storage.remove(clientID: clientID)
    }

    // Only the short-lived access token crosses the WebKit bridge.
    func authorize(clientID: String, code: String? = nil, verifier: String? = nil) async throws -> Access? {
        let attempt = UUID()
        generation = attempt
        var fields = ["client_id": clientID]
        let prior: String?
        if let code, let verifier {
            fields["grant_type"] = "authorization_code"
            fields["code"] = code
            fields["code_verifier"] = verifier
            fields["redirect_uri"] = Loopback.origin + "/callback"
            prior = nil
        } else {
            let saved = current?.client == clientID ? current?.refresh : try storage.read(clientID: clientID)
            guard let saved else { return nil }
            prior = saved
            fields["grant_type"] = "refresh_token"
            fields["refresh_token"] = saved
        }

        var form = URLComponents()
        form.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!,
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.httpBody = form.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await send(request)
        try Task.checkCancellation()
        guard generation == attempt else { throw CancellationError() }
        let status = (response as? HTTPURLResponse)?.statusCode
        if status == 400, prior != nil,
           (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String == "invalid_grant" {
            try signOut(clientID: clientID)
            return nil
        }
        guard status == 200, let result = try? JSONDecoder().decode(Response.self, from: data),
              !result.access_token.isEmpty, result.expires_in > 0 else {
            throw Failure("Spotify couldn’t connect. Please try again.")
        }
        guard let refresh = result.refresh_token ?? prior, !refresh.isEmpty else {
            throw Failure("Spotify didn’t return a refresh token. Connect again.")
        }
        current = (clientID, refresh)
        var warning: String?
        if refresh != prior {
            do { try storage.save(refresh, clientID: clientID) }
            catch { warning = "Connected for this session. macOS couldn’t save the login in Keychain." }
        }
        return Access(token: result.access_token, seconds: result.expires_in, warning: warning)
    }
}
