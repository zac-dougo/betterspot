import SwiftUI

private func clock(_ ms: Int) -> String {
    String(format: "%d:%02d", ms / 60000, (ms / 1000) % 60)
}

struct TrackBrowser: View {
    @ObservedObject var session: Session
    @ObservedObject var library: Library
    let rows: [Track]

    var body: some View {
        let source = library.source
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                if case .album(let album) = source {
                    Sleeve(album: album, size: 58)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(source.title).font(.system(size: 24, weight: .semibold)).lineLimit(1)
                    HStack(spacing: 8) {
                        Text("\(rows.count) \(rows.count == 1 ? "track" : "tracks")")
                        if library.updatingTracks { Text("·  Updating…") }
                    }.foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 8) {
                    Button {
                        SpacebarPlayback.endTextEditing()
                        session.play(rows)
                    } label: { Label("Play", systemImage: "play.fill") }
                    Button {
                        SpacebarPlayback.endTextEditing()
                        session.play(rows, shuffled: true)
                    } label: {
                        Label("Shuffle", systemImage: "shuffle")
                    }
                }.disabled(rows.isEmpty || !session.ready || session.starting || session.queueBusy)
            }.padding(.horizontal, 22).padding(.top, 18).padding(.bottom, 14)
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                    TextField("Search", text: $library.filter).textFieldStyle(.plain)
                        .onSubmit { SpacebarPlayback.endTextEditing() }
                        .help("Search this list")
                    if !library.filter.isEmpty {
                        Button { library.filter = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                Text("Album").frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "clock").frame(width: 44)
                Color.clear.frame(width: 64, height: 1)
            }.font(.callout).foregroundStyle(.secondary).padding(.horizontal, 22).padding(.bottom, 10)
            Divider()
            if library.loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if rows.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "music.note.list").font(.largeTitle)
                    Text(emptyMessage).multilineTextAlignment(.center)
                }.foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows.indices, id: \.self) { index in
                            let track = rows[index]
                            let current = session.now.id == track.id && (source != .queue || index == 0)
                            TrackRow(track: track, current: current, session: session, library: library) {
                                SpacebarPlayback.endTextEditing()
                                session.play(rows, from: index)
                            }
                        }
                    }.padding(.horizontal, 12)
                }.id(source)
            }
        }
    }

    private var emptyMessage: String {
        if !library.filter.isEmpty { return "No tracks match this filter." }
        switch library.source {
        case .album: return "No playable tracks on this album."
        case .artist: return "No releases available."
        case .queue: return "Use Add to Queue on a track, or play a collection."
        case .search: return "Enter a track or artist above and press Return."
        case .liked: return "No liked songs here yet. Search Spotify with ⌘K."
        case .playlist: return "No playable tracks here yet. Use + on a song to add it."
        }
    }
}

private struct TrackRow: View {
    let track: Track
    let current: Bool
    let session: Session
    @ObservedObject var library: Library
    let play: () -> Void
    @State private var hovered = false

    var body: some View {
        let disabled = !session.ready || session.starting || session.queueBusy
        return HStack(spacing: 8) {
            HStack(spacing: 12) {
                Button(action: play) {
                    Sleeve(album: track.release, size: 38)
                        .overlay {
                            if hovered || current {
                                Color.black.opacity(0.52)
                                Image(systemName: hovered ? "play.fill" : "waveform")
                                    .foregroundStyle(.white)
                            }
                        }.contentShape(Rectangle())
                }.disabled(disabled).help("Play \(track.name)").accessibilityLabel("Play \(track.name)")
                VStack(alignment: .leading, spacing: 3) {
                    Button(action: play) {
                        Text(track.name).fontWeight(.medium).foregroundColor(current ? .seafoam : .primary)
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.disabled(disabled)
                    ArtistLinks(track: track, browse: library.browse).font(.callout)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            AlbumLink(track: track, browse: library.browse)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(clock(track.durationMS)).monospacedDigit().foregroundStyle(.secondary).frame(width: 44)
            QueueButton(session: session, track: track)
            AddButton(library: library, track: track)
        }.lineLimit(1).padding(.horizontal, 10).frame(height: 52)
            .buttonStyle(.plain)
            .background(hovered ? Color.white.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .onHover { hovered = $0 }
            .contextMenu {
                Button("Play", action: play).disabled(disabled)
                Button("Add to Queue") { session.enqueue(track) }.disabled(session.starting || session.queueBusy)
                Button("Add to Playlist…") { library.playlistPicker = track }
                Divider()
                ForEach(track.credits, id: \.self) { artist in
                    if !artist.id.isEmpty {
                        Button("View artist • " + artist.name) { library.browse(.artist(artist)) }
                    }
                }
                if let album = track.release {
                    Button("View album • " + album.name) { library.browse(.album(album)) }
                }
                Link("Open on Spotify", destination: URL(string: "https://open.spotify.com/track/" + track.id)!)
            }
    }
}

private struct QueueButton: View {
    let session: Session
    let track: Track
    var body: some View {
        Button { session.enqueue(track) } label: {
            Image(systemName: "text.badge.plus")
                .font(.system(size: 15))
                .frame(width: 28, height: 32).contentShape(Rectangle())
        }.foregroundStyle(.secondary).disabled(session.queueBusy || session.starting)
            .help("Add to Queue").accessibilityLabel("Add \(track.name) to queue")
    }
}

private struct AddButton: View {
    @ObservedObject var library: Library
    let track: Track

    var body: some View {
        let saved = library.saved.contains(track.id)
        let busy = library.adding.contains(track.id)
        let direct = library.destination != nil && !saved && !library.pinning
        let label = direct ? "Add to " + (library.destination?.name ?? "") : "Add to Playlist…"
        return Button {
            if saved || library.pinning { library.playlistPicker = track }
            else { library.add(track) }
        } label: {
            Image(systemName: busy ? "ellipsis" : saved ? "checkmark.circle.fill" : "plus.circle")
                .font(.system(size: 16)).foregroundColor(saved ? .seafoam : .secondary)
                .frame(width: 28, height: 32).contentShape(Rectangle())
        }.disabled(busy || library.creating)
            .accessibilityLabel(label).help(label)
    }
}

struct PlaylistPicker: View {
    @ObservedObject var library: Library
    let track: Track
    @State private var query = ""
    @State private var name = ""

    var body: some View {
        let lists = library.playlists.filter { $0.owned && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)) }
        return VStack(alignment: .leading, spacing: 12) {
            Text("Add to Playlist").font(.title2.weight(.semibold))
            Text(track.name + " · " + track.artists).foregroundStyle(.secondary).lineLimit(1)
            TextField("Search playlists", text: $query).textFieldStyle(.roundedBorder)
            ScrollView {
                LazyVStack(spacing: 2) {
                    if lists.isEmpty {
                        Text("No matching playlists").foregroundStyle(.secondary).padding()
                    }
                    ForEach(lists) { list in
                        let alreadySaved = library.destination?.id == list.id && library.saved.contains(track.id)
                        Button {
                            library.playlistPicker = nil
                            library.pin(list, addingTrack: track)
                        } label: {
                            HStack {
                                PlaylistCover(id: list.id, library: library, revision: library.artworkRevision[list.id])
                                Text(list.name).lineLimit(1)
                                Spacer()
                                Image(systemName: alreadySaved ? "checkmark" : "plus")
                            }.padding(5).contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(alreadySaved || !library.canCreate || library.pinning)
                    }
                }
            }.frame(height: 200)
            Divider()
            HStack {
                TextField("New private playlist", text: $name).textFieldStyle(.roundedBorder)
                Button("Create and Add") {
                    library.playlistPicker = nil
                    library.create(name, addingTrack: track)
                }.disabled(!library.canCreate || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            HStack {
                Text("Pins the playlist for one-click adds.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { library.playlistPicker = nil }.keyboardShortcut(.cancelAction)
            }
        }.frame(width: 355).padding(22)
    }
}

struct Transport: View {
    @ObservedObject var session: Session
    @ObservedObject var library: Library
    let rows: [Track]
    var body: some View {
        let now = session.now
        let track = session.currentTrack
        let inactive = now.id.isEmpty || !session.ready
        return HStack(spacing: 18) {
            HStack(spacing: 10) {
                if let album = track?.release {
                    Button { library.browse(.album(album)) } label: {
                        Sleeve(album: album, size: 54)
                    }.help(album.name).accessibilityLabel("View album " + album.name)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(now.name.isEmpty ? "Nothing playing" : now.name).fontWeight(.semibold)
                    if let track {
                        ArtistLinks(track: track, browse: library.browse).font(.callout)
                        AlbumLink(track: track, browse: library.browse).font(.caption)
                    } else if !now.artists.isEmpty {
                        Text(now.artists).foregroundStyle(.secondary)
                    }
                }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                if let track {
                    HStack(spacing: 2) {
                        QueueButton(session: session, track: track)
                        AddButton(library: library, track: track)
                    }
                }
            }.frame(width: 268)
            VStack(spacing: 5) {
                PlaybackControls(session: session, rows: rows) {
                    Button {
                        SpacebarPlayback.endTextEditing()
                        library.browse(.queue)
                    } label: {
                        Image(systemName: "list.bullet")
                    }.help("Play queue")
                }
                PlaybackProgress(now: now) { session.seek($0) }
                    .id(now.id).disabled(inactive)
            }
            HStack {
                Image(systemName: "speaker.wave.2")
                Slider(value: $session.volume, in: 0...1) { editing in
                    if !editing { session.command("volume", session.volume) }
                }.help("Volume")
            }.frame(width: 148).frame(width: 268, alignment: .trailing).disabled(!session.ready)
        }.controlSize(.small).buttonStyle(.plain).padding(.horizontal, 22).frame(height: 87)
            .background(Color.white.opacity(0.035))
    }
}

struct PlaybackControls<Trailing: View>: View {
    @ObservedObject var session: Session
    let rows: [Track]
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        let inactive = !session.ready || session.now.id.isEmpty
        let playLabel = session.now.paused ? "Play" : "Pause"
        return HStack(spacing: 14) {
            Button {
                SpacebarPlayback.endTextEditing()
                session.play(rows, shuffled: true)
            } label: {
                Image(systemName: "shuffle").frame(width: 30, height: 32).contentShape(Rectangle())
            }
            .disabled(rows.isEmpty || !session.ready || session.starting || session.queueBusy)
            .accessibilityLabel("Shuffle").help("Shuffle this list")
            skip("backward.fill", "previous", "Previous").disabled(inactive)
            Button {
                SpacebarPlayback.endTextEditing()
                session.togglePlayback(fallback: rows)
            } label: {
                Image(systemName: session.now.paused ? "play.circle.fill" : "pause.circle.fill")
                    .font(.system(size: 34))
            }
            .accessibilityLabel(playLabel).help("\(playLabel) (Space)")
            .disabled(!session.canTogglePlayback(fallback: rows))
            skip("forward.fill", "next", "Next").disabled(inactive)
            trailing().frame(width: 30, height: 32)
        }
        .font(.title3).buttonStyle(.plain)
    }

    private func skip(_ symbol: String, _ action: String, _ label: String) -> some View {
        Button {
            SpacebarPlayback.endTextEditing()
            session.command(action)
        } label: {
            Image(systemName: symbol).frame(width: 30, height: 32).contentShape(Rectangle())
        }.accessibilityLabel(label).help(label)
    }
}
