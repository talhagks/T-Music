import SwiftUI

/// Kapak resmi; yoksa parçaya göre renk alan bir plak çizer.
struct Artwork: View {
    @Environment(Library.self) private var library
    let item: MediaItem
    var radius: CGFloat = 8

    private static let palette: [(Color, Color)] = [
        (Color(red: 0.84, green: 0.23, blue: 0.13), Color(red: 1.0, green: 0.80, blue: 0.82)),
        (Color(red: 0.97, green: 0.71, blue: 0.20), Color(red: 0.52, green: 0.12, blue: 0.16)),
        (Color(red: 0.95, green: 0.62, blue: 0.68), Color(red: 0.78, green: 0.17, blue: 0.12)),
        (Color(red: 0.45, green: 0.10, blue: 0.18), Color(red: 0.98, green: 0.66, blue: 0.32)),
        (Color(red: 0.16, green: 0.42, blue: 0.52), Color(red: 0.98, green: 0.80, blue: 0.60)),
    ]

    var body: some View {
        // Boyutu dışarısı belirler; resim taşarsa kırpılır.
        Color.clear
            .overlay {
                if let image = library.art(item) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    placeholder
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .accessibilityHidden(true)
    }

    private var placeholder: some View {
        let colors = Self.palette[Int(item.id.uuid.0) % Self.palette.count]
        return GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            ZStack {
                colors.0
                ZStack {
                    Circle().fill(Color(white: 0.09))
                    ForEach([0.86, 0.72, 0.58], id: \.self) { ring in
                        Circle().stroke(.white.opacity(0.13), lineWidth: max(0.5, size * 0.006)).scaleEffect(ring)
                    }
                    Circle().fill(colors.1).scaleEffect(0.38)
                    Circle().fill(colors.0).scaleEffect(0.07)
                }
                .frame(width: size * 0.8, height: size * 0.8)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

struct ItemActions: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    let item: MediaItem
    @Binding var editing: MediaItem?
    @Binding var deleting: MediaItem?

    var body: some View {
        Button("Sıradaki olarak çal", systemImage: "text.line.first.and.arrowtriangle.forward") { player.playNext(item) }
        Button(item.favorite ? "Favorilerden çıkar" : "Favorilere ekle", systemImage: item.favorite ? "heart.slash" : "heart") {
            library.update(item.id) { $0.favorite.toggle() }
        }
        Menu("Listeye ekle", systemImage: "text.badge.plus") {
            ForEach(library.playlists) { list in
                Button(list.name) { library.add(item, to: list) }
            }
            Button("Yeni liste", systemImage: "plus") {
                library.playlists.append(Playlist(name: "Liste \(library.playlists.count + 1)", items: [item.id]))
            }
        }
        if item.kind == .podcast {
            Button(item.finished ? "Bitmedi olarak işaretle" : "Bitti olarak işaretle", systemImage: "checkmark.circle") {
                library.update(item.id) {
                    $0.finished.toggle()
                    $0.position = 0
                }
            }
        }
        ShareLink("Paylaş", item: library.url(item))
        Button("Düzenle", systemImage: "pencil") { editing = item }
        Divider()
        Button("Sil", systemImage: "trash", role: .destructive) { deleting = item }
    }
}

/// Düzenleme sayfası ve silme onayı.
struct ItemDialogs: ViewModifier {
    @Environment(Library.self) private var library
    @Binding var editing: MediaItem?
    @Binding var deleting: MediaItem?

    func body(content: Content) -> some View {
        content
            .sheet(item: $editing) { EditView(item: $0) }
            .alert("Silinsin mi?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { item in
                Button("Sil", role: .destructive) { library.delete(item) }
                Button("Vazgeç", role: .cancel) {}
            } message: { item in
                Text("“\(item.title)” bu cihazdaki T-Music klasöründen silinecek.")
            }
    }
}

struct EditView: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State var item: MediaItem

    var body: some View {
        NavigationStack {
            Form {
                TextField("Ad", text: $item.title)
                TextField(item.kind == .music ? "Sanatçı" : "Program", text: $item.artist)
                TextField("Albüm", text: $item.album)
                Picker("Bölüm", selection: $item.kind) {
                    ForEach(MediaKind.allCases) { Text($0.title).tag($0) }
                }
            }
            .navigationTitle("Düzenle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kaydet") {
                        library.update(item.id) {
                            $0.title = item.title
                            $0.artist = item.artist
                            $0.album = item.album
                            $0.kind = item.kind
                        }
                        if player.currentID == item.id { player.applySpeed() }
                        dismiss()
                    }
                    .disabled(item.title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct TrackRow: View {
    @Environment(Player.self) private var player
    let item: MediaItem
    let list: [MediaItem]
    @Binding var editing: MediaItem?
    @Binding var deleting: MediaItem?

    var body: some View {
        HStack(spacing: 12) {
            Button { player.play(item, from: list) } label: {
                HStack(spacing: 12) {
                    Artwork(item: item, radius: 6).frame(width: 52, height: 52)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .fontWeight(.medium)
                            .foregroundStyle(player.currentID == item.id ? Color.accentColor : .primary)
                        Text(item.artist.isEmpty ? "Bilinmeyen sanatçı" : item.artist)
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 4)
                    if item.favorite {
                        Image(systemName: "heart.fill").font(.caption).foregroundStyle(.tint).accessibilityLabel("Favori")
                    }
                    Text(timeText(item.duration)).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Menu { ItemActions(item: item, editing: $editing, deleting: $deleting) } label: {
                Image(systemName: "ellipsis").frame(width: 32, height: 44).contentShape(Rectangle())
            }
            .foregroundStyle(.secondary)
            .accessibilityLabel("\(item.title) seçenekleri")
        }
        .contextMenu { ItemActions(item: item, editing: $editing, deleting: $deleting) }
    }
}
