import PhotosUI
import SwiftUI

struct AlbumDraft: Identifiable {
    let id = UUID()
    /// Boşsa yeni albüm oluşturulur.
    var name = ""
    var artist = ""
    var songs: [UUID] = []
    var fromLink = false
    var isNew: Bool { name.isEmpty }
}

struct AlbumEditor: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    let draft: AlbumDraft
    @State private var name: String
    @State private var artist: String
    @State private var selected: Set<UUID>
    @State private var photo: PhotosPickerItem?
    @State private var cover: UIImage?
    @State private var picking = false
    @State private var search = ""
    @State private var link = ""
    @State private var download: Task<Void, Never>?
    @State private var share = 0.0
    @State private var status = ""
    @FocusState private var linkFocused: Bool

    init(draft: AlbumDraft) {
        self.draft = draft
        _name = State(initialValue: draft.name)
        _artist = State(initialValue: draft.artist)
        _selected = State(initialValue: Set(draft.songs))
    }

    private var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 16) {
                        PhotosPicker(selection: $photo, matching: .images) { coverView }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Kapak seç")
                        VStack(spacing: 12) {
                            TextField("Albüm adı", text: $name).font(.headline)
                            Divider()
                            TextField("Sanatçı", text: $artist)
                        }
                    }
                    .padding(.vertical, 4)
                } footer: {
                    Text("Sanatçıyı boş bırakırsan şarkıların kendi sanatçısı kalır.")
                }
                Section {
                    HStack {
                        TextField("https://", text: $link)
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .focused($linkFocused).submitLabel(.go).onSubmit(startDownload)
                            .disabled(download != nil)
                        PasteButton(payloadType: String.self) { texts in
                            Task { @MainActor in
                                if let text = texts.first { link = text }
                            }
                        }
                        .labelStyle(.iconOnly).buttonBorderShape(.capsule)
                    }
                    if download != nil {
                        ProgressView(value: share) { Text(status) }
                        Button("İndirmeyi durdur", role: .destructive) { download?.cancel() }
                    } else {
                        Button("Bağlantıdan indir", systemImage: "arrow.down.circle", action: startDownload)
                            .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                } header: {
                    Text("Bağlantı")
                } footer: {
                    Text("archive.org albüm sayfası ya da doğrudan zip veya MP3 bağlantısı. İndirirken uygulama açık kalsın.")
                }
                Section {
                    Button("Dosyalar’dan şarkı veya klasör ekle", systemImage: "folder.badge.plus") { picking = true }
                        .disabled(library.isImporting)
                    if library.isImporting { ProgressView("Dosyalar ekleniyor") }
                }
                Section("Şarkılar (\(selected.count) seçili)") {
                    TextField("Şarkılarda ara", text: $search)
                    ForEach(library.list(.music, search: search, sort: .title)) { row($0) }
                }
            }
            .navigationTitle(draft.isNew ? "Yeni albüm" : "Albümü düzenle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kaydet") {
                        library.saveAlbum(name: cleanName, artist: artist.trimmingCharacters(in: .whitespacesAndNewlines),
                                          songs: selected, replacing: draft.songs, cover: cover)
                        dismiss()
                    }
                    .disabled(cleanName.isEmpty || selected.isEmpty || library.isImporting || download != nil)
                }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.audio, .folder, .zip], allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls): Task { await add(urls) }
                case .failure(let error): library.message = error.localizedDescription
                }
            }
            .onChange(of: photo) { _, photo in
                Task {
                    guard let photo else { return }
                    if let data = try? await photo.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                        cover = image
                    } else {
                        library.message = "Kapak resmi açılamadı."
                    }
                }
            }
        }
        .tint(Color.accentColor)
        .interactiveDismissDisabled(library.isImporting || download != nil)
        .onAppear { if draft.fromLink { linkFocused = true } }
        .onDisappear { download?.cancel() }
    }

    private func startDownload() {
        guard download == nil, !link.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        linkFocused = false
        share = 0
        status = "Başlıyor"
        download = Task {
            // Ekran kapanınca indirme durmasın.
            UIApplication.shared.isIdleTimerDisabled = true
            defer {
                UIApplication.shared.isIdleTimerDisabled = false
                download = nil
            }
            do {
                let album = try await LinkDownload { value, text in
                    share = min(1, max(0, value))
                    status = text
                }.fetch(link)
                defer { try? FileManager.default.removeItem(at: album.folder) }
                status = "Kitaplığa ekleniyor"
                let added = await library.importFiles([album.folder], as: .music)
                selected.formUnion(added)
                let tagged = added.lazy.compactMap { library.item($0)?.album }.first { !$0.isEmpty }
                if cleanName.isEmpty { name = album.artist.isEmpty ? (tagged ?? album.name) : album.name }
                if artist.isEmpty { artist = album.artist }
                if cover == nil { cover = album.cover }
                link = ""
            } catch {
                let cancelled = error is CancellationError || (error as? URLError)?.code == .cancelled
                if !cancelled { library.message = error.localizedDescription }
            }
        }
    }

    private func add(_ urls: [URL]) async {
        if cleanName.isEmpty, let folder = urls.first(where: \.hasDirectoryPath) { name = folder.lastPathComponent }
        let added = await library.importFiles(urls, as: .music)
        selected.formUnion(added)
        if cleanName.isEmpty, let album = added.lazy.compactMap({ library.item($0)?.album }).first(where: { !$0.isEmpty }) { name = album }
    }

    @ViewBuilder private var coverView: some View {
        let first = library.items.first { selected.contains($0.id) }
        ZStack(alignment: .bottomTrailing) {
            if let cover {
                Color.clear.overlay { Image(uiImage: cover).resizable().scaledToFill() }
            } else if let first {
                Artwork(item: first, radius: 0)
            } else {
                Color(.secondarySystemFill)
            }
            Image(systemName: "photo.badge.plus").font(.footnote).foregroundStyle(.white)
                .padding(7).background(.black.opacity(0.6), in: Circle()).padding(6)
        }
        .frame(width: 104, height: 104)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func row(_ item: MediaItem) -> some View {
        let isOn = selected.contains(item.id)
        return Button {
            if isOn { selected.remove(item.id) } else { selected.insert(item.id) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle").font(.title3)
                    .foregroundStyle(isOn ? Color.accentColor : .secondary)
                Artwork(item: item, radius: 5).frame(width: 40, height: 40)
                VStack(alignment: .leading) {
                    Text(item.title)
                    Text([item.artist, item.album].filter { !$0.isEmpty }.joined(separator: ", "))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
