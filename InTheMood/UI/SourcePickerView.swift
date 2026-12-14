import SwiftUI

struct SourcePickerView: View {
    @Environment(ServiceSession.self) private var services
    @Environment(MoodSession.self) private var mood

    @State private var loadingSource: LibrarySource?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    sourceRow(.likedSongs, icon: "heart.fill", tint: .pink,
                              title: services.likedSongsTitle, subtitle: services.likedSongsSubtitle)
                    sourceRow(.everything, icon: "square.stack.3d.up.fill", tint: .indigo,
                              title: "Everything", subtitle: "\(services.likedSongsTitle) + all playlists")
                }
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
