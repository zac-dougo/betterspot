import AppKit
import WebKit

// Run with the isolated player page built by test-recovery.sh. No Spotify login or network calls.
@main
struct PlaybackRecoveryTests {
    @MainActor static func wait(_ session: Session, until done: () -> Bool) async throws {
        for _ in 0..<500 {
            if done() { return }
            if let error = session.error { fatalError(error) }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        fatalError("Timed out waiting for the WebKit player")
    }

    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let session = Session()
        try await wait(session) { session.ready }
        session.volume = 0.12
        session.library.query = "keep this search"
        let tracks = (0..<125).map { Track(id: String($0), name: "Test", artists: "A", album: "B", durationMS: 100) }
        session.play(tracks, shuffled: true)
        try await wait(session) { !session.starting }
        precondition(session.error == nil, session.error ?? "")
        precondition(session.ready && session.library.query == "keep this search")
        let order = session.queue
        precondition(order.count == tracks.count && Set(order) == Set(tracks))
        let submitted = try await session.web.evaluateJavaScript("JSON.parse(sessionStorage.batch)") as? [String]
        precondition(submitted == Array(order.prefix(100)).map(\.uri))

        session.play(tracks, from: 4)
        try await wait(session) { !session.starting }
        precondition(session.error?.contains("404") == true)
        precondition(session.queue == order)
        let attempts = try await session.web.evaluateJavaScript("sessionStorage.attempts") as? String
        precondition(attempts == "4")
        print("WebKit playback recovery, shuffle order, volume and retry limit passed")
    }
}
