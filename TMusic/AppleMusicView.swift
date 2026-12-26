import MediaPlayer
import SwiftUI

/// Apple Music'te arama; şarkı ve albümleri kitaplığa ekler.
struct AppleMusicView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var songs: [AppleSong] = []
    @State private var albums: [AppleAlbum] = []
    @State private var path: [AppleAlbum] = []
    @State private var busy = false
    @State private var note: String?
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    HStack {
                        TextField("Şarkı, albüm ya da bağlantı", text: $text)
                            .autocorrectionDisabled().textInputAutocapitalization(.never)
                            .focused($focused).submitLabel(.search)
                            .onSubmit { Task { await find() } }
                        PasteButton(payloadType: String.self) { texts in
                            Task { @MainActor in
                                guard let first = texts.first else { return }
                                text = first
                                await find()
                            }
                        }
                        .labelStyle(.iconOnly).buttonBorderShape(.capsule)
                    }
                    Button("Bul", systemImage: "magnifyingglass") { Task { await find() } }
                        .disabled(busy || text.trimmingCharacters(in: .whitespaces).isEmpty)
                } footer: {
                    Text("Eklediklerin Apple Music aboneliğinle internetten çalar, dosya olarak inmez.")
                }
                if busy {
                    ProgressView("Aranıyor").frame(maxWidth: .infinity)
                } else if let note {
                    Text(note).foregroundStyle(.secondary)
                }
                if !albums.isEmpty {
                    Section("Albümler") {
                        ForEach(albums) { album in
                            NavigationLink(value: album) {
                                AppleRow(art: album.art, title: album.title, detail: "\(album.artist), \(album.count) şarkı")
                            }
                        }
                    }
                }
                if !songs.isEmpty {
                    Section("Şarkılar") { ForEach(songs) { AppleSongRow(song: $0) } }
                }
            }
            .navigationTitle("Apple Music")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Bitti") { dismiss() } } }
            .navigationDestination(for: AppleAlbum.self) { AppleAlbumView(album: $0) }
        }
        .tint(Color.accentColor)
        .task {
            // İzin, hesabın ülkesini öğrenmek ve çalmak için gerekir.
            _ = await MPMediaLibrary.requestAuthorization()
            focused = true
        }
    }

    private func find() async {
        let wanted = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty, !busy else { return }
        focused = false
        busy = true
        note = nil
        defer { busy = false }
        do {
            if AppleCatalog.isLink(wanted) {
                songs = []
                albums = []
                switch try await AppleCatalog.resolve(wanted) {
                case .song(let song): songs = [song]
                case .album(let album): path = [album]
                }
            } else {
                async let foundSongs = AppleCatalog.songs(wanted)
                async let foundAlbums = AppleCatalog.albums(wanted)
                (songs, albums) = try await (foundSongs, foundAlbums)
                if songs.isEmpty, albums.isEmpty { note = "“\(wanted)” için sonuç yok." }
            }
        } catch {
            songs = []
            albums = []
            note = error.localizedDescription
        }
    }
}

private struct AppleRow: View {
    let art: String
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 12) {
            RemoteArt(address: art, radius: 6, icon: "music.note").frame(width: 50, height: 50)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            .lineLimit(1)
        }
    }
}

private struct AppleSongRow: View {
    @Environment(Library.self) private var library
    let song: AppleSong

    var body: some View {
        let added = library.items.contains { $0.apple == song.id }
        HStack {
            AppleRow(art: song.art, title: song.title, detail: "\(song.artist), \(timeText(song.duration))")
            Spacer(minLength: 0)
            Button { Task { await library.addApple([song]) } } label: {
                Image(systemName: added ? "checkmark.circle.fill" : "plus.circle").font(.title2)
                    .foregroundStyle(added ? Color.green : Color.accentColor)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(added)
            .accessibilityLabel(added ? "\(song.title) eklendi" : "\(song.title), ekle")
        }
    }
}

private struct AppleAlbumView: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(Dialogs.self) private var dialogs
    let album: AppleAlbum
    @State private var songs: [AppleSong] = []
    @State private var loading = true
    @State private var problem: String?

    var body: some View {
        let ids = Set(songs.map(\.id))
        let owned = library.items.filter { $0.apple.map(ids.contains) == true }
        let complete = !songs.isEmpty && owned.count >= songs.count
        List {
            VStack(spacing: 14) {
                RemoteArt(address: album.art, radius: 12, icon: "music.note").frame(width: 200, height: 200)
                VStack(spacing: 4) {
                    Text(album.title).font(.title2.bold()).multilineTextAlignment(.center)
                    Text(album.artist).foregroundStyle(.secondary)
                }
                if !songs.isEmpty {
                    Button { if complete { play(owned) } else { Task { await library.addApple(songs) } } } label: {
                        HStack(spacing: 8) {
                            Image(systemName: complete ? "opticaldisc" : "plus")
                            Text(complete ? "Plağı çal" : "Albümü ekle")
                        }
                        .font(.headline).foregroundStyle(.white).padding(.horizontal, 28).frame(minHeight: 50)
                        .background(Color("Brand"), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity)
            .listRowSeparator(.hidden)
            if loading {
                ProgressView("Şarkılar yükleniyor").frame(maxWidth: .infinity).listRowSeparator(.hidden)
            } else if let problem {
                VStack(alignment: .leading, spacing: 8) {
                    Text(problem)
                    Button("Yeniden dene") { Task { await load() } }
                }
            }
            ForEach(songs) { AppleSongRow(song: $0) }
        }
        .listStyle(.plain)
        .navigationTitle(album.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { if songs.isEmpty { await load() } }
    }

    private func load() async {
        loading = true
        problem = nil
        do {
            songs = try await AppleCatalog.tracks(of: album)
            if songs.isEmpty { problem = "Bu albümde Apple Music’te çalınabilen şarkı yok." }
        } catch {
            if !(error is CancellationError), (error as? URLError)?.code != .cancelled { problem = error.localizedDescription }
        }
        loading = false
    }

    private func play(_ owned: [MediaItem]) {
        let list = songs.compactMap { song in owned.first { $0.apple == song.id } }
        dialogs.appleMusic = false
        Task {
            // Pencere kapanmadan tam ekran oynatıcı açılamaz.
            try? await Task.sleep(for: .milliseconds(600))
            player.playAll(list, shuffled: false, album: true)
        }
    }
}
