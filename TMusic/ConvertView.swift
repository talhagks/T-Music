import SwiftUI
import UniformTypeIdentifiers

/// Bağlantıdaki ya da Dosyalar'daki videoyu şarkı veya video olarak ekler.
struct ConvertView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State var link = ""
    @State private var asSong = true
    @State private var picking = false
    @State private var download: Task<Void, Never>?
    @State private var share = 0.0
    @State private var status = ""
    @FocusState private var focused: Bool

    private var busy: Bool { download != nil || library.isImporting }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Ne olarak eklensin", selection: $asSong) {
                        Text("Şarkı (yalnızca ses)").tag(true)
                        Text("Video").tag(false)
                    }
                    .pickerStyle(.inline).labelsHidden().disabled(busy)
                } header: {
                    Text("Ne olarak eklensin")
                }
                Section {
                    HStack {
                        TextField("https://", text: $link)
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .focused($focused).submitLabel(.go).onSubmit(start).disabled(busy)
                        PasteButton(payloadType: String.self) { texts in
                            Task { @MainActor in
                                if let text = texts.first { link = text }
                            }
                        }
                        .labelStyle(.iconOnly).buttonBorderShape(.capsule).disabled(busy)
                    }
                    if download != nil {
                        ProgressView(value: share) { Text(status) }
                        Button("Durdur", role: .destructive) { download?.cancel() }
                    } else {
                        Button("Bağlantıdan ekle", systemImage: "arrow.down.circle", action: start)
                            .disabled(busy || link.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                } header: {
                    Text("Bağlantı")
                } footer: {
                    Text("Doğrudan video dosyasına giden bağlantı, örneğin sonu .mp4 olan. YouTube bağlantıları çalışmaz. İndirirken uygulama açık kalsın.")
                }
                Section {
                    Button("Dosyalar’dan video seç", systemImage: "folder") { picking = true }.disabled(busy)
                    if library.isImporting, download == nil { ProgressView("Ekleniyor") }
                }
            }
            .navigationTitle("Video ekle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Bitti") { dismiss() }.disabled(busy) }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.movie], allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls): Task { await add(urls) }
                case .failure(let error): library.message = error.localizedDescription
                }
            }
        }
        .tint(Color.accentColor)
        .interactiveDismissDisabled(busy)
        .onDisappear { download?.cancel() }
    }

    private func start() {
        guard !busy, !link.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        focused = false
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
                let found = try await LinkDownload { value, text in
                    share = min(1, max(0, value))
                    status = text
                }.fetch(link)
                defer { try? FileManager.default.removeItem(at: found.folder) }
                status = "Ekleniyor"
                await add(try FileManager.default.contentsOfDirectory(at: found.folder, includingPropertiesForKeys: nil))
                link = ""
            } catch {
                let cancelled = error is CancellationError || (error as? URLError)?.code == .cancelled
                if !cancelled { library.message = error.localizedDescription }
            }
        }
    }

    private func add(_ files: [URL]) async {
        let videos = files.filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .movie) == true }
        let others = files.filter { !videos.contains($0) }
        // Bağlantı ses dosyası çıkarsa dönüştürmeye gerek yok.
        if !others.isEmpty, await !library.importFiles(others, as: .music).isEmpty, library.message == nil {
            library.message = "Eklendi. Müzik bölümünde bulabilirsin."
        }
        guard !videos.isEmpty else { return }
        if asSong {
            await library.extractAudio(videos)
        } else if await !library.importFiles(videos, as: .podcast).isEmpty, library.message == nil {
            library.message = "Eklendi. Podcast bölümünde bulabilirsin."
        }
    }
}
