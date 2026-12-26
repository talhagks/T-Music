import SwiftUI

struct PlaylistsView: View {
    @Environment(Library.self) private var library
    @State private var naming = false
    @State private var name = ""

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 240), spacing: 18, alignment: .top)], spacing: 24) {
                NavigationLink {
                    TracksPage(title: "Favoriler", subtitle: "Kalp verdiğin her şey", items: library.favorites) { FavoritesCover() }
                } label: {
                    card("Favoriler", library.favorites.count) { FavoritesCover() }
                }
                ForEach(library.playlists) { list in
                    let items = list.items.compactMap { library.item($0) }
                    NavigationLink { PlaylistView(id: list.id) } label: {
                        card(list.name, items.count) { Mosaic(items: items) }
                    }
                    .contextMenu {
                        Button("Listeyi sil", systemImage: "trash", role: .destructive) {
                            library.playlists.removeAll { $0.id == list.id }
                        }
                    }
                }
                Button {
                    name = ""
                    naming = true
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(.secondarySystemFill))
                            .aspectRatio(1, contentMode: .fit)
                            .overlay { Image(systemName: "plus").font(.largeTitle).foregroundStyle(.secondary) }
                        Text("Yeni liste").font(.subheadline.weight(.medium))
                    }
                }
            }
            .buttonStyle(.plain)
            .padding()
        }
        .navigationTitle("Listeler")
        .alert("Yeni liste", isPresented: $naming) {
            TextField("Liste adı", text: $name)
            Button("Oluştur") {
                let clean = name.trimmingCharacters(in: .whitespaces)
                if !clean.isEmpty { library.playlists.append(Playlist(name: clean)) }
            }
            Button("Vazgeç", role: .cancel) {}
        }
    }

    private func card(_ title: String, _ count: Int, @ViewBuilder cover: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            cover().aspectRatio(1, contentMode: .fit)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.medium)).lineLimit(1)
                Text("\(count) parça").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
    }
}

struct FavoritesCover: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(LinearGradient(colors: [Color(red: 0.95, green: 0.45, blue: 0.42), Color("Brand")], startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay { Image(systemName: "heart.fill").font(.system(size: 54)).foregroundStyle(.white) }
            .accessibilityHidden(true)
    }
}

struct PlaylistView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @State private var renaming = false
    @State private var deleting = false
    @State private var name = ""

    var body: some View {
        if let i = library.playlists.firstIndex(where: { $0.id == id }) {
            let list = library.playlists[i]
            let items = list.items.compactMap { library.item($0) }
            TracksPage(
                title: list.name,
                subtitle: "Liste",
                items: items,
                remove: { library.playlists[i].items.remove(atOffsets: $0) },
                move: { library.playlists[i].items.move(fromOffsets: $0, toOffset: $1) }
            ) { Mosaic(items: items, radius: 12) }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { EditButton() }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Liste seçenekleri", systemImage: "ellipsis") {
                        Button("Yeniden adlandır", systemImage: "pencil") {
                            name = list.name
                            renaming = true
                        }
                        let hidden = !items.isEmpty && items.allSatisfy { $0.listOnly == true }
                        Button(hidden ? "Müzik bölümünde göster" : "Müzik bölümünden gizle", systemImage: hidden ? "eye" : "eye.slash") {
                            library.setListOnly(!hidden, for: list)
                        }
                        .disabled(items.isEmpty)
                        Button("Listeyi sil", systemImage: "trash", role: .destructive) { deleting = true }
                    }
                }
            }
            .alert("Yeniden adlandır", isPresented: $renaming) {
                TextField("Liste adı", text: $name)
                Button("Kaydet") {
                    let clean = name.trimmingCharacters(in: .whitespaces)
                    if !clean.isEmpty { library.playlists[i].name = clean }
                }
                Button("Vazgeç", role: .cancel) {}
            }
            .confirmationDialog("“\(list.name)” silinsin mi? \(items.contains { $0.listOnly == true && $0.service != nil } ? "Yalnızca bu listede olan Spotify şarkıları da kaldırılır." : "Parçalar kitaplığında kalır.")", isPresented: $deleting, titleVisibility: .visible) {
                Button("Listeyi sil", role: .destructive) {
                    dismiss()
                    library.playlists.removeAll { $0.id == id }
                }
            }
        }
    }
}
