import SwiftUI
import WebKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct Betterspot: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var session = Session()

    var body: some Scene {
        Window("Betterspot", id: "player") {
            VStack(spacing: 0) {
                if let error = session.error {
                    Banner(text: error) { session.error = nil }
                }
                ZStack {
                    // Keep the audio engine attached to the window during playback.
                    PlayerView(web: session.web)
                        .frame(width: session.signedIn ? 1 : nil, height: session.signedIn ? 1 : nil)
                        .allowsHitTesting(!session.signedIn)
                        .accessibilityHidden(session.signedIn)
                    if session.signedIn {
                        Workspace(session: session, library: session.library)
                    }
                }
            }
            .frame(minWidth: 860, minHeight: 560)
            .preferredColorScheme(.dark)
            .tint(.seafoam)
        }.defaultSize(width: 1110, height: 720)
        .commands {
            CommandGroup(after: .appSettings) {
                Button("Reconnect to Spotify") { session.reconnect() }
                Button("Sign Out") { session.signOut() }
                Button("Copy playback diagnostics") { session.command("diagnostics") }
                    .disabled(!session.ready)
            }
        }

        MenuBarExtra("Betterspot", systemImage: "b.square.fill") {
            MenuBarPlayer(session: session, library: session.library)
        }
        .menuBarExtraStyle(.window)
    }
}

struct PlayerView: NSViewRepresentable {
    let web: WKWebView
    func makeNSView(context: Context) -> WKWebView { web }
    func updateNSView(_ view: WKWebView, context: Context) {}
}

extension Color {
    static let seafoam = Color(red: 0.53, green: 0.91, blue: 0.74)
    static let ink = Color(red: 0.07, green: 0.085, blue: 0.095)
}

struct Banner: View {
    let text: String
    let close: () -> Void
    var body: some View {
        HStack {
            Image(systemName: "exclamationmark.circle").foregroundColor(.orange)
            Text(text).textSelection(.enabled)
            Spacer()
            Button(action: close) { Image(systemName: "xmark") }.buttonStyle(.plain)
        }.padding(12).background(Color.orange.opacity(0.12))
    }
}

struct Workspace: View {
    @ObservedObject var session: Session
    @ObservedObject var library: Library
    @FocusState private var searching: Bool
    @State private var creating = false
    @State private var title = ""

    var body: some View {
        let rows = library.visibleTracks(queue: session.queue)
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                sidebar.frame(width: 224).background(.black.opacity(0.23))
                Divider()
                VStack(spacing: 0) {
                    topBar
                    Divider()
                    if let message = library.error {
                        Banner(text: message) { library.error = nil }
                    }
                    if case .artist(let artist) = library.source {
                        ArtistPage(artist: artist, library: library)
                    } else {
                        TrackBrowser(session: session, library: library, rows: rows)
                    }
                }
            }
            Divider()
            Transport(session: session, library: library, rows: rows)
        }
        .background(Color.ink)
        .background {
            SpacebarMonitor {
                session.togglePlayback(fallback: library.visibleTracks(queue: session.queue))
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .overlay(alignment: .bottom) {
            if let notice = library.notice {
                Text(notice).font(.callout).lineLimit(1)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                    .padding(.bottom, 98).allowsHitTesting(false)
                    .task(id: notice) {
                        try? await Task.sleep(nanoseconds: 2_400_000_000)
                        if !Task.isCancelled && library.notice == notice { library.notice = nil }
                    }
            }
        }
        .sheet(item: $library.playlistPicker) { track in
            PlaylistPicker(library: library, track: track)
        }
        .sheet(isPresented: $creating) {
            VStack(alignment: .leading, spacing: 16) {
                Text("New private playlist").font(.title2.bold())
                TextField("Playlist name", text: $title).textFieldStyle(.roundedBorder)
                Text("Pin it as your destination and keep browsing here.").foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("Cancel") { creating = false }.keyboardShortcut(.cancelAction)
                    Button("Create and pin") { library.create(title); creating = false }
                        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !library.canCreate)
                        .keyboardShortcut(.defaultAction)
                }
            }.padding(24).frame(width: 390)
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 5) {
            sourceButton(.liked, "heart.fill").padding(.top, 14)
            sourceButton(.queue, "list.bullet")
            Divider().padding(.vertical, 9)
            HStack {
                Text("Playlists").font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Button { title = ""; creating = true } label: { Image(systemName: "plus") }
                    .disabled(!library.canCreate).keyboardShortcut("n").help("New private playlist (⌘N)")
            }.padding(.horizontal, 10).padding(.bottom, 6)
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(library.playlists) { list in
                        sourceButton(.playlist(list))
                            .contextMenu {
                                if list.owned {
                                    Button("Pin as destination") { library.pin(list) }
                                        .disabled(!library.adding.isEmpty || library.creating)
                                }
                                Link("Open on Spotify", destination: URL(string: "https://open.spotify.com/playlist/" + list.id)!)
                            }
                    }
                }
            }
            Divider()
            HStack {
                Circle().fill(session.ready ? Color.seafoam : .orange).frame(width: 7, height: 7)
                Text(session.ready ? "This Mac" : "Connecting…").foregroundStyle(.secondary)
                Spacer()
                Button { library.refresh() } label: { Image(systemName: "arrow.clockwise") }
                    .help("Reload library").keyboardShortcut("r").disabled(library.creating || !library.adding.isEmpty)
                Menu {
                    Button("Copy playback diagnostics") { session.command("diagnostics") }.disabled(!session.ready)
                    Button("Reconnect to Spotify") { session.reconnect() }
                    Divider()
                    Button("Sign Out") { session.signOut() }
                } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).fixedSize()
            }.padding(10)
        }.buttonStyle(.plain).padding(.horizontal, 10)
    }

    private func sourceButton(_ source: Source, _ symbol: String? = nil) -> some View {
        Button {
            SpacebarPlayback.endTextEditing()
            library.browse(source)
        } label: {
            HStack(spacing: 10) {
                if case .playlist(let list) = source {
                    PlaylistCover(id: list.id, library: library, revision: library.artworkRevision[list.id])
                } else if let symbol {
                    Image(systemName: symbol).frame(width: 16)
                }
                Text(source.title).lineLimit(1)
                Spacer(minLength: 0)
                if case .playlist(let list) = source, library.destination?.id == list.id {
                    Image(systemName: "pin.fill").font(.caption).foregroundStyle(Color.seafoam)
                }
            }.padding(.horizontal, 10).padding(.vertical, symbol == nil ? 5 : 10).contentShape(Rectangle())
                .foregroundColor(library.source == source ? .seafoam : .white.opacity(0.86))
                .background(library.source == source ? Color.seafoam.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 7))
        }.help(source.title)
    }

    private var topBar: some View {
        HStack(spacing: 14) {
            if library.canGoBack {
                Button { library.back() } label: {
                    Image(systemName: "chevron.left").frame(width: 22, height: 28).contentShape(Rectangle())
                }.buttonStyle(.plain).keyboardShortcut("[").help("Back (⌘[)")
            }
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search Spotify", text: $library.query)
                    .textFieldStyle(.plain).focused($searching)
                    .onSubmit {
                        searching = false
                        SpacebarPlayback.endTextEditing()
                        library.browse(.search)
                    }
                Button("⌘K") { searching = true }.buttonStyle(.plain).keyboardShortcut("k").foregroundStyle(.secondary)
            }.padding(.vertical, 7).padding(.horizontal, 10).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            Spacer(minLength: 0)
            if library.pinning || library.creating { ProgressView().controlSize(.small) }
            Menu {
                Button("New private playlist…") { title = ""; creating = true }.disabled(!library.canCreate)
                if library.destination != nil { Button("Unpin") { library.pin(nil) } }
                Divider()
                ForEach(library.playlists.filter(\.owned)) { list in
                    Button(list.name) { library.pin(list) }
                }
            } label: {
                Label(library.destination?.name ?? "Pin playlist", systemImage: "pin.fill")
                    .lineLimit(1).foregroundColor(library.destination == nil ? .secondary : .seafoam)
            }.menuStyle(.borderlessButton).frame(maxWidth: 220)
                .disabled(!library.adding.isEmpty || library.creating)
                .help("Choose where the + buttons add tracks")
        }.padding(.horizontal, 22).padding(.vertical, 14)
    }
}
