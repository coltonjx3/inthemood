import SwiftUI

struct SourcePickerView: View {
    @Environment(ServiceSession.self) private var services
    @Environment(MoodSession.self) private var mood
    @Environment(\.screenShape) private var shape

    @State private var loadingSource: LibrarySource?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Group {
                if shape == .wide {
                    wideLayout
                } else {
                    List {
                        wholeLibrarySection
                        playlistsSection
                    }
                }
            }
            .navigationTitle("Pick your music")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Switch service", systemImage: "arrow.triangle.2.circlepath") {
                            mood.reset()
                            services.disconnect()
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .refreshable { await loadPlaylists() }
            .task { await loadPlaylists() }
            .overlay {
                if let source = loadingSource {
                    loadingOverlay(source)
                }
            }
            .alert("Couldn't load tracks", isPresented: .init(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    /// On a wide screen (a foldable opened up): the whole-library choices on
    /// the left, playlists on the right — or one list if the sheet is narrow.
    private var wideLayout: some View {
        GeometryReader { geo in
            if geo.size.width >= 640 {
                HStack(spacing: 0) {
                    List { wholeLibrarySection }
                        .frame(width: min(380, geo.size.width * 0.42))
                    Divider().ignoresSafeArea(edges: .bottom)
                    List { playlistsSection }
                }
            } else {
                List {
                    wholeLibrarySection
                    playlistsSection
                }
            }
        }
    }

    private var wholeLibrarySection: some View {
        Section {
            sourceRow(.likedSongs, icon: "heart.fill", tint: .pink,
                      title: services.likedSongsTitle, subtitle: services.likedSongsSubtitle)
            sourceRow(.everything, icon: "square.stack.3d.up.fill", tint: .indigo,
                      title: "Everything", subtitle: "\(services.likedSongsTitle) + all playlists")
        }
    }

    private var playlistsSection: some View {
        Section("Playlists") {
            if services.isLoadingPlaylists && services.playlists.isEmpty {
                HStack {
                    ProgressView()
                    Text("Loading playlists…").foregroundStyle(.secondary)
                }
            }
            ForEach(services.playlists) { playlist in
                playlistRow(playlist)
            }
        }
    }

    private func sourceRow(_ source: LibrarySource, icon: String, tint: Color,
                           title: String, subtitle: String) -> some View {
        Button {
            Task { await select(source) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(tint)
                    .frame(width: 44, height: 44)
                    .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading) {
                    Text(title).fontWeight(.medium)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .tint(.primary)
    }

    private func playlistRow(_ playlist: PlaylistInfo) -> some View {
        Button {
            Task { await select(.playlist(id: playlist.id, name: playlist.name)) }
        } label: {
            HStack(spacing: 12) {
                AsyncImage(url: playlist.artworkURL) { image in
                    image.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    Image(systemName: "music.note.list")
                        .foregroundStyle(.secondary)
                }
                .frame(width: 44, height: 44)
                .background(.quaternary)
                .clipShape(RoundedRectangle(cornerRadius: 8))

                VStack(alignment: .leading) {
                    Text(playlist.name).fontWeight(.medium).lineLimit(1)
                    if let count = playlist.trackCount {
                        Text("\(count) tracks").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .tint(.primary)
    }

    private func loadingOverlay(_ source: LibrarySource) -> some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView().controlSize(.large)
                Text(services.analysisStatus
                     ?? services.loadStatus
                     ?? (mood.isPreparing ? "Analyzing vibes…" : "Loading “\(source.title)”…"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
        }
    }

    private func loadPlaylists() async {
        do { try await services.loadPlaylists() }
        catch { errorMessage = error.localizedDescription }
    }

    private func select(_ source: LibrarySource) async {
        loadingSource = source
        defer { loadingSource = nil }
        do {
            try await services.loadTracks(for: source)
            await mood.prepare(tracks: services.tracks)
            services.source = source
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
