import SwiftUI

struct MenuBarPlayer: View {
    @ObservedObject var session: Session
    @ObservedObject var library: Library
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if let glass = NSClassFromString("NSGlassEffectView") as? NSView.Type {
            PlayerGlass(glass: glass, content: player).fixedSize()
        } else {
            player.background(.regularMaterial)
        }
    }

    private var player: some View {
        let now = session.now
        let rows = library.visibleTracks(queue: session.queue)
        return VStack(spacing: 12) {
            HStack(spacing: 12) {
                Sleeve(album: session.currentTrack?.release, size: 54)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                VStack(alignment: .leading, spacing: 4) {
                    Text(now.name.isEmpty ? "Betterspot" : now.name)
                        .font(.headline)
                    Text(subtitle(hasTracks: !rows.isEmpty))
                        .font(.callout).foregroundStyle(Color.primary.opacity(0.68))
                }
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            }
            if now.duration > 0 {
                PlaybackProgress(now: now) { session.seek($0) }
                    .id(now.id).disabled(!session.ready)
            }
            if let error = session.error {
                Text(error).font(.callout).foregroundStyle(.orange).lineLimit(3)
            }
            if session.signedIn {
                PlaybackControls(session: session, rows: rows) {
                    Button(action: showPlayer) {
                        Image(systemName: "arrow.up.right.square")
                            .frame(width: 30, height: 32).contentShape(Rectangle())
                    }.accessibilityLabel("Open Betterspot").help("Open Betterspot")
                }
            } else {
                Button("Open Betterspot", action: showPlayer)
            }
        }
        .padding(16).frame(width: 300)
        .background {
            if session.signedIn {
                SpacebarMonitor {
                    session.togglePlayback(fallback: library.visibleTracks(queue: session.queue))
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }

    private func subtitle(hasTracks: Bool) -> String {
        if !session.signedIn { return "Connect to Spotify in Betterspot" }
        if !session.ready { return "Connecting to Spotify…" }
        if !session.now.id.isEmpty { return session.now.artists }
        if session.canStartQueue { return "Play queue" }
        return hasTracks ? library.source.title : "Choose a track in Betterspot"
    }

    private func showPlayer() {
        openWindow(id: "player")
        NSApp.activate(ignoringOtherApps: true)
    }
}

// The macOS 14 SDK used by the local build predates NSGlassEffectView.
// Embed the controls as its content so AppKit can adapt them to the glass.
private struct PlayerGlass<Content: View>: NSViewRepresentable {
    let glass: NSView.Type
    let content: Content

    func makeCoordinator() -> NSHostingView<Content> {
        NSHostingView(rootView: content)
    }

    func makeNSView(context: Context) -> NSView {
        let view = glass.init()
        view.setValue(18, forKey: "cornerRadius")
        view.setValue(context.coordinator, forKey: "contentView")
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.rootView = content
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> CGSize? {
        context.coordinator.fittingSize
    }
}
