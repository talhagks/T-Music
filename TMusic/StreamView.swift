import AuthenticationServices
import MediaPlayer
import SwiftUI

/// Apple Music ya da Spotify'da arama; şarkı ve albümleri kitaplığa ekler.
struct StreamView: View {
    @Environment(\.dismiss) private var dismiss
    let service: StreamService
    @State private var lists: [StreamAlbum] = []
    @State private var text = ""
    @State private var songs: [StreamSong] = []
    @State private var albums: [StreamAlbum] = []
    @State private var path: [StreamAlbum] = []
    @State private var busy = false
    @State private var note: String?
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if service == .spotify, !Spotify.shared.connected { SpotifySetup() } else { browser }
            }
            .navigationTitle(service.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if service == .spotify, Spotify.shared.connected {
                    ToolbarItem(placement: .cancellationAction) { Button("Bağlantıyı kes") { Spotify.shared.disconnect() } }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Bitti") { dismiss() } }
            }
            .navigationDestination(for: StreamAlbum.self) { StreamAlbumView(album: $0) }
        }
        .tint(Color.accentColor)
    }

    private var browser: some View {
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
                Text(service == .apple ? "Eklediklerin Apple Music aboneliğinle internetten çalar, dosya olarak inmez."
                     : "Eklediklerini Spotify uygulaması çalar. Spotify açılırsa sol üstten T-Music’e dönebilirsin.")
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
                            StreamRow(art: album.art, title: album.title, detail: "\(album.artist), \(album.count) şarkı")
                        }
                    }
                }
            }
            if songs.isEmpty, albums.isEmpty, !lists.isEmpty {
                Section("Çalma listelerin") {
                    ForEach(lists) { list in
                        NavigationLink(value: list) { StreamRow(art: list.art, title: list.title, detail: list.artist) }
                    }
                }
            }
            if !songs.isEmpty {
                Section("Şarkılar") { ForEach(songs) { StreamSongRow(song: $0) } }
            }
        }
        .task {
            // İzin, hesabın ülkesini öğrenmek ve çalmak için gerekir.
            if service == .apple { _ = await MPMediaLibrary.requestAuthorization() } else {
                lists = (try? await SpotifyCatalog.playlists()) ?? []
                if !lists.isEmpty { return }
            }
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
            if service == .apple ? AppleCatalog.isLink(wanted) : SpotifyCatalog.isLink(wanted) {
                songs = []
                albums = []
                switch service == .apple ? try await AppleCatalog.resolve(wanted) : try await SpotifyCatalog.resolve(wanted) {
                case .song(let song): songs = [song]
                case .album(let album): path = [album]
                }
            } else if service == .spotify {
                (songs, albums) = try await SpotifyCatalog.search(wanted)
                if songs.isEmpty, albums.isEmpty { note = "“\(wanted)” için sonuç yok." }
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

private struct StreamRow: View {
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

private struct StreamSongRow: View {
    @Environment(Library.self) private var library
    let song: StreamSong

    var body: some View {
        let added = library.items.contains { $0.service == song.service && $0.remoteID == song.id }
        HStack {
            StreamRow(art: song.art, title: song.title, detail: "\(song.artist), \(timeText(song.duration))")
            Spacer(minLength: 0)
            Button { Task { await library.addStream([song]) } } label: {
                Image(systemName: added ? "checkmark.circle.fill" : "plus.circle").font(.title2)
                    .foregroundStyle(added ? Color.green : Color.accentColor)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(added)
            .accessibilityLabel(added ? "\(song.title) eklendi" : "\(song.title), ekle")
        }
    }
}

private struct StreamAlbumView: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(Dialogs.self) private var dialogs
    let album: StreamAlbum
    @State private var songs: [StreamSong] = []
    @State private var loading = true
    @State private var problem: String?

    var body: some View {
        let ids = Set(songs.map(\.id))
        let owned = library.items.filter { $0.service == album.service && $0.remoteID.map(ids.contains) == true }
        let complete = !songs.isEmpty && owned.count >= songs.count
        List {
            VStack(spacing: 14) {
                RemoteArt(address: album.art, radius: 12, icon: "music.note").frame(width: 200, height: 200)
                VStack(spacing: 4) {
                    Text(album.title).font(.title2.bold()).multilineTextAlignment(.center)
                    Text(album.artist).foregroundStyle(.secondary)
                }
                if !songs.isEmpty {
                    Button { if complete { play(owned) } else { Task { await add() } } } label: {
                        HStack(spacing: 8) {
                            Image(systemName: complete ? "opticaldisc" : "plus")
                            Text(complete ? (album.isPlaylist ? "Çal" : "Plağı çal") : (album.isPlaylist ? "Listeyi ekle" : "Albümü ekle"))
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
            ForEach(songs) { StreamSongRow(song: $0) }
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
            songs = album.service == .apple ? try await AppleCatalog.tracks(of: album) : try await SpotifyCatalog.tracks(of: album)
            if songs.isEmpty { problem = "Burada çalınabilen şarkı yok." }
        } catch {
            if !(error is CancellationError), (error as? URLError)?.code != .cancelled { problem = error.localizedDescription }
        }
        loading = false
    }

    private func add() async {
        await library.addStream(songs)
        guard album.isPlaylist else { return }
        let ids = songs.compactMap { song in library.items.first { $0.service == song.service && $0.remoteID == song.id }?.id }
        if let i = library.playlists.firstIndex(where: { $0.name == album.title }) {
            library.playlists[i].items += ids.filter { !library.playlists[i].items.contains($0) }
        } else {
            library.playlists.append(Playlist(name: album.title, items: ids))
        }
    }

    private func play(_ owned: [MediaItem]) {
        let list = songs.compactMap { song in owned.first { $0.remoteID == song.id } }
        dialogs.stream = nil
        Task {
            // Pencere kapanmadan tam ekran oynatıcı açılamaz.
            try? await Task.sleep(for: .milliseconds(600))
            player.playAll(list, shuffled: false, album: !album.isPlaylist)
        }
    }
}

/// Spotify'a ilk bağlanma.
private struct SpotifySetup: View {
    @State private var id = Spotify.shared.clientID
    @State private var busy = false
    @State private var copied = false
    @State private var note: String?

    var body: some View {
        Form {
            Section {
                Text("Spotify, her uygulama için ücretsiz bir kayıt istiyor. Bunu bir kez yapman yeterli. Spotify Premium gerekir.")
                Link("Spotify geliştirici sayfasını aç", destination: URL(string: "https://developer.spotify.com/dashboard")!)
            }
            Section {
                Text("Create app’e bas. Ada T-Music yaz, API olarak Web API’yi seç. Redirect URI alanına şunu yapıştır:")
                HStack {
                    Text(Spotify.redirect).monospaced().textSelection(.enabled)
                    Spacer()
                    Button(copied ? "Kopyalandı" : "Kopyala") {
                        UIPasteboard.general.string = Spotify.redirect
                        copied = true
                    }
                }
            } header: {
                Text("1. Kaydı oluştur")
            }
            Section {
                TextField("Client ID", text: $id).autocorrectionDisabled().textInputAutocapitalization(.never).monospaced()
                Button(busy ? "Bağlanıyor" : "Spotify’a bağlan") { Task { await connect() } }
                    .disabled(busy || id.trimmingCharacters(in: .whitespaces).isEmpty)
                if let note { Text(note).foregroundStyle(.red) }
            } header: {
                Text("2. Client ID’yi yapıştır")
            } footer: {
                Text("Client secret gerekmez, onu kimseyle paylaşma.")
            }
        }
    }

    private func connect() async {
        busy = true
        note = nil
        defer { busy = false }
        Spotify.shared.clientID = id
        do { try await Spotify.shared.connect() } catch {
            let cancelled = (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin
            if !cancelled { note = error.localizedDescription }
        }
    }
}
