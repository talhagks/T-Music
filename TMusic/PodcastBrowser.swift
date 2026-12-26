import SwiftUI

struct RemoteArt: View {
    let address: String
    var radius: CGFloat = 10
    var icon = "mic.fill"

    var body: some View {
        Color(.secondarySystemFill)
            .overlay {
                AsyncImage(url: URL(string: PodcastService.secure(address))) { $0.resizable().scaledToFill() } placeholder: {
                    Image(systemName: icon).foregroundStyle(.secondary)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Podcast arama ve Apple Podcasts bağlantısı yapıştırma.
struct FindPodcastView: View {
    @Environment(\.dismiss) private var dismiss
    @State var text: String
    @State private var results: [Show] = []
    @State private var path: [PodcastService.Target] = []
    @State private var busy = false
    @State private var note: String?
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    HStack {
                        TextField("Podcast adı ya da bağlantı", text: $text)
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
                    Text("Apple Podcasts’te Paylaş > Bağlantıyı Kopyala deyip buraya yapıştırabilirsin.")
                }
                if busy {
                    ProgressView("Aranıyor").frame(maxWidth: .infinity)
                } else if let note {
                    Text(note).foregroundStyle(.secondary)
                }
                ForEach(results) { show in
                    NavigationLink(value: PodcastService.Target(show: show)) {
                        HStack(spacing: 12) {
                            RemoteArt(address: show.art, radius: 8).frame(width: 60, height: 60)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(show.title).lineLimit(2)
                                Text(show.author).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Podcast bul")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Kapat") { dismiss() } } }
            .navigationDestination(for: PodcastService.Target.self) { ShowView(show: $0.show, shared: $0.episode) }
        }
        .tint(Color.accentColor)
        .task { if text.isEmpty { focused = true } else { await find() } }
    }

    private func find() async {
        let wanted = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty, !busy else { return }
        focused = false
        busy = true
        note = nil
        defer { busy = false }
        do {
            if PodcastService.isLink(wanted) {
                results = []
                path = [try await PodcastService.resolve(wanted)]
            } else {
                results = try await PodcastService.search(wanted)
                if results.isEmpty { note = "“\(wanted)” için podcast bulunamadı." }
            }
        } catch {
            results = []
            note = error.localizedDescription
        }
    }
}

struct ShowView: View {
    @Environment(Library.self) private var library
    let show: Show
    var shared: String?
    @State private var episodes: [Episode] = []
    @State private var search = ""
    @State private var loading = true
    @State private var problem: String?

    var body: some View {
        let followed = library.shows.contains { $0.feed == show.feed }
        let highlight = shared.flatMap { id in episodes.first { $0.id == id } }
        let list = search.isEmpty ? episodes : episodes.filter { $0.title.localizedStandardContains(search) }
        List {
            HStack(spacing: 16) {
                RemoteArt(address: show.art, radius: 12).frame(width: 112, height: 112)
                VStack(alignment: .leading, spacing: 6) {
                    Text(show.title).font(.title3.bold()).lineLimit(3)
                    if !show.author.isEmpty { Text(show.author).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
                    Button {
                        if followed { library.shows.removeAll { $0.feed == show.feed } } else { library.shows.append(show) }
                    } label: {
                        Label(followed ? "Takip ediliyor" : "Takip et", systemImage: followed ? "checkmark" : "plus")
                    }
                    .buttonStyle(.bordered).buttonBorderShape(.capsule)
                }
            }
            .listRowSeparator(.hidden)
            if loading {
                ProgressView("Bölümler yükleniyor").frame(maxWidth: .infinity).listRowSeparator(.hidden)
            } else if let problem {
                VStack(alignment: .leading, spacing: 8) {
                    Text(problem)
                    Button("Yeniden dene") { Task { await load() } }
                }
            }
            if let highlight, search.isEmpty {
                Section("Paylaştığın bölüm") { EpisodeRow(episode: highlight, show: show) }
            }
            if !episodes.isEmpty {
                Section("Bölümler (\(episodes.count))") {
                    ForEach(list) { EpisodeRow(episode: $0, show: show) }
                }
            }
        }
        .listStyle(.plain)
        .searchable(text: $search, prompt: "Bölüm ara")
        .navigationTitle(show.title)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { if episodes.isEmpty { await load() } }
    }

    private func load() async {
        problem = nil
        do { episodes = try await PodcastService.load(show).episodes } catch {
            if !(error is CancellationError), (error as? URLError)?.code != .cancelled { problem = error.localizedDescription }
        }
        loading = false
    }
}

struct EpisodeRow: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(EpisodeDownloads.self) private var downloads
    let episode: Episode
    let show: Show
    @State private var youtube: YouTubeSearch?

    var body: some View {
        let item = library.items.first { $0.episode == episode.id }
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(episode.title).lineLimit(3)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if episode.watchURL != nil, item?.isVideo != true {
                button("play.tv", "Videoyu izle") { if let video = library.watch(episode, of: show) { open(video) } }
            } else if episode.watchURL == nil {
                button("play.rectangle", "YouTube’da izle") {
                    player.pause()
                    youtube = YouTubeSearch(show: show.title, episode: episode.title)
                }
            }
            if let item {
                button("play.circle.fill", "Oynat") {
                    if item.isVideo { open(item) } else if player.currentID != item.id { player.play(item, from: [item]) } else { player.resume() }
                }
            } else if let share = downloads.progress[episode.id] {
                Button { downloads.cancel(episode.id) } label: {
                    ZStack {
                        Circle().stroke(Color(.secondarySystemFill), lineWidth: 3)
                        Circle().trim(from: 0, to: max(0.02, share)).stroke(Color.accentColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Image(systemName: "stop.fill").font(.caption2)
                    }
                    .frame(width: 28, height: 28).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("İndirmeyi durdur, yüzde \(Int(share * 100))")
            } else {
                button("arrow.down.circle", "İndir") { downloads.start(episode, of: show) }
            }
        }
        .buttonStyle(.plain)
        .fullScreenCover(item: $youtube) { SafariPage(url: $0.url).ignoresSafeArea() }
    }

    /// Oynatıcı bu pencerenin altından açıldığı için önce pencere kapanır.
    private func open(_ video: MediaItem) {
        let covered = Dialogs.shared.findPodcast != nil
        Dialogs.shared.findPodcast = nil
        if player.currentID != video.id { player.play(video, from: [video]) } else { player.resume() }
        Task {
            if covered { try? await Task.sleep(for: .seconds(0.6)) }
            player.showPlayer = true
        }
    }

    private func button(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.title2).foregroundStyle(Color.accentColor)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("\(episode.title), \(label)")
    }

    private var detail: String {
        var parts: [String] = []
        if let date = episode.date {
            parts.append(date.formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "tr"))))
        }
        if episode.duration > 0 { parts.append(timeText(episode.duration)) }
        if episode.watchURL != nil { parts.append("Video") }
        return parts.joined(separator: ", ")
    }
}
