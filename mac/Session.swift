import SwiftUI
import WebKit

@MainActor
final class Session: NSObject, ObservableObject, WKNavigationDelegate, WKScriptMessageHandler, WKScriptMessageHandlerWithReply {
    let web: WKWebView
    let library = Library()
    @Published var signedIn = false
    @Published var ready = false
    @Published var error: String?
    @Published var now = NowPlaying()
    @Published private var order = PlayOrder()
    @Published private(set) var queueBusy = false
    private var playbackSession = UUID()
    private var recovery: (order: PlayOrder, timeout: Task<Void, Never>)?
    var queue: [Track] {
        if order.index == nil, let currentTrack { return [currentTrack] + order.upcoming }
        return order.upcoming
    }
    enum ToggleAction: Equatable {
        case pause, resume, playQueue, playFallback
    }

    static func toggleAction(
        ready: Bool,
        starting: Bool,
        queueBusy: Bool,
        nowID: String,
        paused: Bool,
        canStartQueue: Bool,
        hasFallbackTracks: Bool
    ) -> ToggleAction? {
        guard ready, !starting else { return nil }
        if !nowID.isEmpty { return paused ? .resume : .pause }
        guard !queueBusy else { return nil }
        if canStartQueue { return .playQueue }
        if hasFallbackTracks { return .playFallback }
        return nil
    }

    var canStartQueue: Bool { now.id.isEmpty && order.index == nil && !order.tracks.isEmpty }

    func canTogglePlayback(fallback tracks: [Track] = []) -> Bool {
        toggleAction(fallback: tracks) != nil
    }

    func togglePlayback(fallback tracks: [Track] = []) {
        switch toggleAction(fallback: tracks) {
        case .pause: command("pause")
        case .resume: command("resume")
        case .playQueue: play(order.tracks)
        case .playFallback: play(tracks)
        case nil: break
        }
    }

    private func toggleAction(fallback tracks: [Track]) -> ToggleAction? {
        Self.toggleAction(
            ready: ready,
            starting: starting,
            queueBusy: queueBusy,
            nowID: now.id,
            paused: now.paused,
            canStartQueue: canStartQueue,
            hasFallbackTracks: !tracks.isEmpty
        )
    }

    func seek(_ position: Int) {
        let prior = now
        now.position = position
        now.sampled = Date()
        let sample = now.sampled
        command("seek", position) { [weak self] success in
            if !success, self?.now.sampled == sample { self?.now = prior }
        }
    }

    var currentTrack: Track? {
        guard !now.id.isEmpty else { return nil }
        if let current = order.current, current.id == now.id { return current }
        return order.tracks.first { $0.id == now.id } ?? library.tracks.first { $0.id == now.id }
            ?? Track(id: now.id, name: now.name, artists: now.artists, album: "", durationMS: now.duration)
    }
    @Published var starting = false
    @Published var volume = 0.35
    private let auth = SpotifyAuth()
    private var clientID: String?
    private var serving = false
    private var signingOut = false
    private var server: Loopback?
    private let url = URL(string: Loopback.origin + "/")!

    override init() {
        let config = WKWebViewConfiguration()
        config.mediaTypesRequiringUserActionForPlayback = []
        web = WKWebView(frame: .zero, configuration: config)
        super.init()
        web.navigationDelegate = self
        config.userContentController.add(self, name: "betterspot")
        config.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "betterspotAuth")
        do {
            server = try Loopback()
            server?.start(ready: { [weak self] in
                self?.serving = true
                self?.reconnect()
            }, failure: { [weak self] reason in
                self?.serving = false
                self?.error = "Cannot open port 8765. Quit the Node probe or other Betterspot window and reopen. " + reason
            })
        } catch { self.error = error.localizedDescription }
    }

    func signOut() {
        guard let clientID, !signingOut else { return }
        cancelRecovery()
        signingOut = true
        Task {
            defer { signingOut = false }
            do {
                try await auth.signOut(clientID: clientID)
                // Clear Spotify's login cookies in this app only, so a different user can sign in.
                let cookies = web.configuration.websiteDataStore.httpCookieStore
                for cookie in await cookies.allCookies() where cookie.domain == "spotify.com" || cookie.domain.hasSuffix(".spotify.com") {
                    await cookies.deleteCookie(cookie)
                }
                signingOut = false
                reconnect()
            } catch { self.error = error.localizedDescription }
        }
    }

    func reconnect() {
        guard serving, !signingOut else { return }
        cancelRecovery()
        ready = false
        starting = false
        signedIn = false
        now = NowPlaying()
        order = PlayOrder()
        playbackSession = UUID()
        queueBusy = false
        error = nil
        volume = 0.35
        library.reset()
        web.load(URLRequest(url: url))
    }

    private nonisolated func trusted(_ message: WKScriptMessage) -> Bool {
        let origin = message.frameInfo.securityOrigin
        return message.frameInfo.isMainFrame && origin.protocol == "http" &&
            origin.host == "127.0.0.1" && origin.port == 8765
    }

    nonisolated func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                                          replyHandler: @escaping (Any?, String?) -> Void) {
        guard trusted(message), let request = message.body as? [String: String],
              let client = request["clientID"], !client.isEmpty else {
            replyHandler(nil, "Untrusted sign-in request.")
            return
        }
        Task { @MainActor in
            guard serving, !signingOut else { replyHandler(nil, "Player unavailable."); return }
            clientID = client
            do {
                let result = try await auth.authorize(clientID: client, code: request["code"], verifier: request["verifier"])
                guard let result, !signingOut else {
                    replyHandler(NSNull(), nil)
                    if recovery != nil { receive("expired", [:]) }
                    return
                }
                if let warning = result.warning { error = warning }
                library.authorize(SpotifyAPI(token: result.token))
                signedIn = true
                replyHandler(["access_token": result.token, "expires_in": result.seconds], nil)
            } catch {
                replyHandler(nil, error.localizedDescription)
            }
        }
    }

    nonisolated func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard trusted(message), let data = message.body as? [String: Any], let type = data["type"] as? String else { return }
        DispatchQueue.main.async { [self] in receive(type, data) }
    }

    private func receive(_ type: String, _ data: [String: Any]) {
        switch type {
        case "expired":
            reconnect()
            error = "Spotify login expired. Please connect again."
        case "ready":
            ready = true
            if let recovery {
                recovery.timeout.cancel()
                self.recovery = nil
                startPlayback(recovery.order, retry: true)
            }
        case "offline": ready = false
        case "error":
            cancelRecovery()
            error = data["message"] as? String
        case "state":
            let previous = now
            now = NowPlaying(id: data["id"] as? String ?? "", name: data["name"] as? String ?? "",
                             artists: data["artists"] as? String ?? "", paused: data["paused"] as? Bool ?? true,
                             position: data["position"] as? Int ?? 0, duration: data["duration"] as? Int ?? 0)
            let restarted = previous.duration > 0 && previous.elapsed(at: Date()) >= previous.duration - 800 &&
                now.position < 800 && !now.paused
            if now.id != order.current?.id || restarted {
                order.observe(now.id, restarted: restarted)
            }
            continueIfNeeded()
        default: break
        }
    }

    func play(_ tracks: [Track], from index: Int = 0, shuffled: Bool = false) {
        guard ready, !starting, !queueBusy, tracks.indices.contains(index) else { return }
        error = nil
        startPlayback(PlayOrder(PlayOrder.make(tracks, from: index, shuffled: shuffled)), retry: false)
    }

    private func startPlayback(_ next: PlayOrder, retry: Bool) {
        starting = true
        let generation = playbackSession
        let script = """
            if (retry) await window.control('volume', volume)
            return await window.control('play', uris)
            """
        web.callAsyncJavaScript(script,
            arguments: ["uris": next.initialURIs, "retry": retry, "volume": volume],
            in: nil, in: .page) { [weak self] result in
            guard let self, self.playbackSession == generation else { return }
            self.starting = false
            guard !self.signingOut else { return }
            switch result {
            case .success(let value) where value as? String == "deviceMissing":
                if retry {
                    self.error = "Spotify couldn’t find this player (404). Choose Reconnect to Spotify."
                } else {
                    self.reloadPlayer(for: next)
                }
            case .success:
                self.order = next
                self.order.started()
            case .failure(let failure):
                self.error = failure.userInfoForDisplay
            }
        }
    }

    // Reusing a disconnected SDK instance can leave it waiting indefinitely for ready.
    // Reload only WebKit so the library, navigation and exact shuffle order survive.
    private func reloadPlayer(for next: PlayOrder) {
        starting = true
        ready = false
        now = NowPlaying()
        let timeout = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 20_000_000_000) } catch { return }
            self?.cancelRecovery()
            self?.error = "Player timed out. Choose Reconnect to Spotify."
        }
        recovery = (next, timeout)
        web.load(URLRequest(url: url))
    }

    private func cancelRecovery() {
        guard let recovery else { return }
        recovery.timeout.cancel()
        self.recovery = nil
        starting = false
    }

    func enqueue(_ track: Track) {
        guard !starting, !queueBusy else { return }
        if now.id.isEmpty && order.index == nil {
            order.enqueue(track)
            library.notice = "Queued “\(track.name)”"
            return
        }
        guard ready else { error = "The player is offline."; return }
        queueBusy = true
        let generation = playbackSession
        let current = currentTrack
        command("enqueue", track.uri) { [weak self] success in
            guard let self, self.playbackSession == generation else { return }
            self.queueBusy = false
            guard success else { return }
            if self.order.index == nil, let current {
                self.order = PlayOrder([current])
                self.order.started()
            }
            self.order.enqueue(track)
            self.library.notice = "Queued “\(track.name)”"
        }
    }

    private func continueIfNeeded() {
        guard ready, !starting, !queueBusy, !now.paused,
              order.current?.id == now.id, let next = order.continuation else { return }
        queueBusy = true
        let generation = playbackSession
        command("enqueue", next.uri) { [weak self] success in
            guard let self, self.playbackSession == generation else { return }
            self.queueBusy = false
            if success { self.order.continued() }
        }
    }

    func command(_ action: String, _ value: Any = 0, completion: ((Bool) -> Void)? = nil) {
        web.callAsyncJavaScript("return await window.control(action, value)",
            arguments: ["action": action, "value": value], in: nil, in: .page) { [weak self] result in
            switch result {
            case .success(let value):
                if action == "diagnostics", let text = value as? String {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    self?.library.notice = "Playback diagnostics copied"
                }
                completion?(true)
            case .failure(let failure):
                self?.error = failure.userInfoForDisplay
                completion?(false)
            }
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError failure: Error) {
        if (failure as NSError).code != NSURLErrorCancelled { DispatchQueue.main.async { [self] in error = failure.localizedDescription } }
    }
    nonisolated func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        DispatchQueue.main.async { [self] in
            reconnect()
            error = "The audio process closed. Please reconnect."
        }
    }
}

private extension Error {
    var userInfoForDisplay: String {
        (self as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String ?? localizedDescription
    }
}

struct NowPlaying {
    var id = ""
    var name = ""
    var artists = ""
    var paused = true
    var position = 0
    var duration = 0
    var sampled = Date()

    func elapsed(at time: Date) -> Int {
        min(duration, position + (paused ? 0 : max(0, Int(time.timeIntervalSince(sampled) * 1000))))
    }
}
