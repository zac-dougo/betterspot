import SwiftUI

struct Sleeve: View {
    let album: Album?
    let size: CGFloat

    var body: some View {
        AsyncImage(url: album?.artwork) { phase in
            if let image = phase.image {
                image.resizable().scaledToFit()
            } else {
                ZStack {
                    Color.primary.opacity(0.07)
                    Image(systemName: "music.note").foregroundStyle(.secondary).font(.system(size: size * 0.37))
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct AlbumLink: View {
    let track: Track
    let browse: @MainActor (Source) -> Void
    @State private var hovered = false

    var body: some View {
        if let album = track.release {
            Button { browse(.album(album)) } label: {
                Text(album.name).underline(hovered)
                    .foregroundColor(hovered ? .seafoam : .secondary)
            }
            .buttonStyle(.plain)
            .onHover { hovered = $0 }
            .help("View album • " + album.name)
            .accessibilityAddTraits(.isLink)
        } else {
            Text(track.album).foregroundStyle(.secondary)
        }
    }
}

struct ArtistLinks: View {
    let track: Track
    let browse: @MainActor (Source) -> Void

    @State private var hovered = false

    // Link individual credits, including artist names that contain commas.
    private var names: AttributedString {
        var result = AttributedString()
        for artist in track.credits {
            if !result.characters.isEmpty { result += AttributedString(", ") }
            var text = AttributedString(artist.name)
            if !artist.id.isEmpty {
                text.link = URL(string: "https://open.spotify.com/artist/" + artist.id)
            }
            result += text
        }
        return result
    }

    var body: some View {
        if track.credits.isEmpty {
            Text(track.artists).foregroundStyle(.secondary)
        } else {
            Text(names)
                .tint(hovered ? .white : Color.white.opacity(0.6))
                .onHover { hovered = $0 }
                .environment(\.openURL, OpenURLAction { url in
                    guard let artist = track.credits.first(where: { $0.id == url.lastPathComponent }) else {
                        return .discarded
                    }
                    browse(.artist(artist))
                    return .handled
                })
                .help(track.artists)
        }
    }
}

struct ArtistPage: View {
    let artist: Artist
    @ObservedObject var library: Library

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(artist.name).font(.system(size: 26, weight: .bold)).lineLimit(2)
            HStack {
                Text("Albums and singles").font(.headline)
                Spacer()
                Link("Open on Spotify ↗", destination: URL(string: "https://open.spotify.com/artist/" + artist.id)!)
            }
            Divider()
            if library.loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if library.albums.isEmpty {
                Text("No releases available.").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 136), spacing: 14)], spacing: 20) {
                        ForEach(library.albums) { album in
                            Button { library.browse(.album(album)) } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    Sleeve(album: album, size: 132)
                                    Text(album.name).lineLimit(2, reservesSpace: true)
                                        .multilineTextAlignment(.leading).frame(width: 132, alignment: .leading)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain).help(album.name)
                        }
                    }
                }.id(artist.id)
            }
        }.padding(22)
    }
}

struct PlaylistCover: View {
    let id: String
    let library: Library
    let revision: UUID?
    @State private var covers: [URL?] = []

    var body: some View {
        Group {
            if covers.count > 1 {
                VStack(spacing: 0) {
                    HStack(spacing: 0) { tile(0, 17); tile(1, 17) }
                    HStack(spacing: 0) { tile(2, 17); tile(3, 17) }
                }
            } else {
                tile(0, 34)
            }
        }
        .frame(width: 34, height: 34)
        .accessibilityHidden(true)
        .task(id: revision) {
            if let result = await library.playlistArtwork(id), !Task.isCancelled {
                covers = result
            }
        }
    }

    private func tile(_ index: Int, _ size: CGFloat) -> some View {
        AsyncImage(url: covers.indices.contains(index) ? covers[index] : nil) { phase in
            if let image = phase.image {
                image.resizable().scaledToFit()
            } else {
                ZStack {
                    Color.white.opacity(0.07)
                    Image(systemName: "music.note").font(.system(size: size * 0.4)).foregroundStyle(.secondary)
                }
            }
        }.frame(width: size, height: size)
    }
}
