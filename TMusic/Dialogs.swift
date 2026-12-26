import Observation
import SwiftUI
import UniformTypeIdentifiers

/// Uygulamanın her yerinden açılan pencereler.
@MainActor @Observable
final class Dialogs {
    static let shared = Dialogs()
    var editing: MediaItem?
    var deleting: MediaItem?
    var album: AlbumDraft?
    var purchases = false
    var removingSpotify = false
    var stream: StreamService?
    var findPodcast: PodcastQuery?
    var picking = false
    /// Seçilen videoların yalnızca sesi alınsın.
    private(set) var converting = false
    private(set) var pickingKind = MediaKind.music

    func pick(_ kind: MediaKind, converting: Bool = false) {
        self.converting = converting
        pickingKind = kind
        picking = true
    }
}

struct PodcastQuery: Identifiable {
    let id = UUID()
    var text = ""
}

/// Pencereleri gösterir. Tam ekran oynatıcı açıkken onları oynatıcı gösterir (`active`).
struct DialogHost: ViewModifier {
    @Environment(Library.self) private var library
    @Environment(Dialogs.self) private var dialogs
    let active: Bool

    func body(content: Content) -> some View {
        content
            .sheet(item: Binding(get: { active ? dialogs.editing : nil }, set: { dialogs.editing = $0 })) { EditView(item: $0) }
            .sheet(item: Binding(get: { active ? dialogs.album : nil }, set: { dialogs.album = $0 })) {
                AlbumEditor(draft: $0).modifier(MessageAlert(active: true))
            }
            .sheet(item: Binding(get: { active ? dialogs.findPodcast : nil }, set: { dialogs.findPodcast = $0 })) {
                FindPodcastView(text: $0.text).modifier(MessageAlert(active: true))
            }
            .sheet(isPresented: Binding(get: { active && dialogs.purchases }, set: { dialogs.purchases = $0 })) {
                PurchasesView().modifier(MessageAlert(active: true))
            }
            .sheet(item: Binding(get: { active ? dialogs.stream : nil }, set: { dialogs.stream = $0 })) {
                StreamView(service: $0).modifier(MessageAlert(active: true))
            }
            .alert("Silinsin mi?", isPresented: Binding(
                get: { active && dialogs.deleting != nil },
                set: { if !$0 { dialogs.deleting = nil } }
            ), presenting: dialogs.deleting) { item in
                Button("Sil", role: .destructive) { library.delete(item) }
                Button("Vazgeç", role: .cancel) {}
            } message: { item in
                Text(item.stream != nil ? "“\(item.title)” T-Music’ten kaldırılacak." : item.service == nil ? "“\(item.title)” bu cihazdaki T-Music klasöründen silinecek."
                     : "“\(item.title)” T-Music’ten kaldırılacak. \(item.service?.title ?? "") kitaplığın değişmez.")
            }
            .fileImporter(isPresented: Binding(get: { active && dialogs.picking }, set: { dialogs.picking = $0 }),
                          allowedContentTypes: dialogs.converting ? [.movie] : [.audio, .movie, .folder, .zip], allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls):
                    let kind = dialogs.pickingKind
                    let converting = dialogs.converting
                    Task { if converting { await library.extractAudio(urls) } else { await library.importFiles(urls, as: kind) } }
                case .failure(let error):
                    library.message = error.localizedDescription
                }
            }
            .background {
                Color.clear.alert("Spotify şarkıları silinsin mi?", isPresented: Binding(
                    get: { active && dialogs.removingSpotify }, set: { dialogs.removingSpotify = $0 }
                )) {
                    Button("Sil", role: .destructive) { library.removeSpotify() }
                    Button("Vazgeç", role: .cancel) {}
                } message: {
                    Text("\(library.items.filter { $0.service == .spotify }.count) şarkı T-Music’ten ve listelerinden kaldırılacak. Spotify hesabın değişmez.")
                }
            }
            .background {
                // Ayrı görünümde: aynı görünümdeki iki uyarı birbirini engelleyebilir.
                Color.clear.modifier(MessageAlert(active: active && dialogs.album == nil && !dialogs.purchases && dialogs.stream == nil && dialogs.findPodcast == nil))
            }
    }
}

struct MessageAlert: ViewModifier {
    @Environment(Library.self) private var library
    let active: Bool

    func body(content: Content) -> some View {
        content.alert("T-Music", isPresented: Binding(
            get: { active && library.message != nil },
            set: { if !$0 { library.message = nil } }
        )) {
            Button("Tamam", role: .cancel) {}
        } message: {
            Text(library.message ?? "")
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
                if item.service == nil, item.stream == nil {
                    Picker("Bölüm", selection: $item.kind) {
                        ForEach(MediaKind.allCases) { Text($0.title).tag($0) }
                    }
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
        .tint(Color.accentColor)
        .presentationDetents([.medium, .large])
    }
}
