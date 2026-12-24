import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    let kind: MediaKind
    @AppStorage("sort") private var sort = SortOrder.newest
    @State private var search = ""
    @State private var picking = false
    @State private var editing: MediaItem?
    @State private var deleting: MediaItem?

    var body: some View {
        let list = library.list(kind, search: search, sort: sort)
        Group {
            if list.isEmpty {
                if search.isEmpty { empty } else { ContentUnavailableView.search(text: search) }
            } else if kind == .music {
                music(list)
            } else {
                podcasts(list)
            }
        }
        .navigationTitle(kind.title)
        .searchable(text: $search, prompt: "Ara")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if library.isImporting { ProgressView().accessibilityLabel("Dosyalar ekleniyor") }
                Menu("Sırala", systemImage: "arrow.up.arrow.down") {
                    Picker("Sırala", selection: $sort) {
                        ForEach(SortOrder.allCases) { Text($0.title).tag($0) }
                    }
                }
                Button("Dosya ekle", systemImage: "plus") { picking = true }
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.audio, .movie], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): Task { await library.importFiles(urls, as: kind) }
            case .failure(let error): library.message = error.localizedDescription
            }
        }
        .modifier(ItemDialogs(editing: $editing, deleting: $deleting))
    }

    private var empty: some View {
        ContentUnavailableView {
            Label(kind == .music ? "Henüz müzik yok" : "Henüz podcast yok",
                  systemImage: kind == .music ? "music.note" : "play.rectangle")
        } description: {
            Text(kind == .music
                 ? "Dosyalar uygulamasından MP3’lerini seç."
                 : "Dosyalar uygulamasından video veya ses podcast’lerini seç.")
        } actions: {
            Button("Dosya ekle") { picking = true }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(library.isImporting)
        }
    }

    private func music(_ list: [MediaItem]) -> some View {
        List {
            HStack(spacing: 12) {
                Button { player.playAll(list, shuffled: false) } label: {
                    HStack { Image(systemName: "play.fill"); Text("Çal") }.frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                Button { player.playAll(list, shuffled: true) } label: {
                    HStack { Image(systemName: "shuffle"); Text("Karışık") }.frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.large)
            .fontWeight(.semibold)
            .listRowSeparator(.hidden)
            ForEach(list) { item in
                TrackRow(item: item, list: list, editing: $editing, deleting: $deleting)
                    .swipeActions(edge: .trailing) {
                        Button("Sil", systemImage: "trash") { deleting = item }.tint(.red)
                    }
                    .swipeActions(edge: .leading) {
                        Button("Favori", systemImage: "heart") { library.update(item.id) { $0.favorite.toggle() } }.tint(.pink)
                    }
            }
        }
        .listStyle(.plain)
    }

    private func podcasts(_ list: [MediaItem]) -> some View {
        let recent = list.filter(\.inProgress).max { ($0.lastPlayed ?? .distantPast) < ($1.lastPlayed ?? .distantPast) }
        return ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if let recent, search.isEmpty { resumeCard(recent, list) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 20, alignment: .top)], spacing: 24) {
                    ForEach(list) { item in
                        PodcastCard(item: item, list: list, editing: $editing, deleting: $deleting)
                    }
                }
            }
            .padding()
        }
    }

    private func resumeCard(_ item: MediaItem, _ list: [MediaItem]) -> some View {
        Button {
            player.play(item, from: list)
            player.showPlayer = true
        } label: {
            HStack(spacing: 14) {
                Artwork(item: item, radius: 8).frame(width: 120, height: 68)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Kaldığın yerden devam et").font(.subheadline)
                    Text(item.title).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "play.fill").font(.title2)
            }
            .foregroundStyle(.white)
            .padding(14)
            .background(Color("Brand"), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

struct PodcastCard: View {
    @Environment(Player.self) private var player
    let item: MediaItem
    let list: [MediaItem]
    @Binding var editing: MediaItem?
    @Binding var deleting: MediaItem?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: open) {
                Artwork(item: item, radius: 14)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .overlay(alignment: .bottomTrailing) {
                        Text(timeText(item.duration))
                            .font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(.white)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 6))
                            .padding(10)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(item.title), oynat")
            if item.inProgress { ProgressView(value: item.progress).accessibilityLabel("İzlenen") }
            HStack(alignment: .top) {
                Button(action: open) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                            .foregroundStyle(player.currentID == item.id ? Color.accentColor : .primary)
                        Text(detail).font(.subheadline).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Menu { ItemActions(item: item, editing: $editing, deleting: $deleting) } label: {
                    Image(systemName: "ellipsis").frame(width: 44, height: 36).contentShape(Rectangle())
                }
                .foregroundStyle(.secondary)
                .accessibilityLabel("\(item.title) seçenekleri")
            }
        }
        .contextMenu { ItemActions(item: item, editing: $editing, deleting: $deleting) }
    }

    private var detail: String {
        let state = item.finished ? "Bitti"
            : item.inProgress ? "\(timeText(item.duration - item.position)) kaldı"
            : item.isVideo ? "Video" : "Ses"
        return item.artist.isEmpty ? state : "\(item.artist), \(state)"
    }

    private func open() {
        if player.currentID != item.id { player.play(item, from: list) }
        player.showPlayer = true
    }
}
