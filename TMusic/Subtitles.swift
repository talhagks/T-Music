import AVFoundation
import Observation
import Speech
import SwiftUI

struct Cue: Codable, Hashable {
    var start: Double
    var end: Double
    var text: String
}

/// Podcast altyazıları: yayının verdiği metin ya da cihazda konuşmadan üretilen yazı.
@MainActor @Observable
final class Subtitles {
    static let shared = Subtitles()
    /// Hazırlanan parça -> 0...1
    private(set) var progress: [UUID: Double] = [:]
    /// Sözü aranan şarkılar ve bulunamayanların nedeni.
    private(set) var searching: Set<UUID> = []
    private(set) var lyricProblem: [UUID: String] = [:]
    private var loaded: [UUID: [Cue]] = [:]
    @ObservationIgnored private var missing: Set<UUID> = []
    @ObservationIgnored private var last: Task<Void, Never>?
    @ObservationIgnored private var jobs: [UUID: Task<Void, Never>] = [:]

    nonisolated private static let folder = Library.support.appending(path: "Subtitles")
    nonisolated private static func file(_ id: UUID) -> URL { folder.appending(path: "\(id.uuidString).json") }

    static var canCreate: Bool {
        if #available(iOS 26, *) { true } else { false }
    }

    func cues(_ id: UUID) -> [Cue] {
        if let cues = loaded[id] { return cues }
        if missing.contains(id) { return [] }
        guard let data = try? Data(contentsOf: Self.file(id)), let cues = try? JSONDecoder().decode([Cue].self, from: data) else {
            missing.insert(id)
            return []
        }
        Task { loaded[id] = cues }
        return cues
    }

    private func save(_ cues: [Cue], for id: UUID) {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(cues).write(to: Self.file(id), options: .atomic)
        missing.remove(id)
        loaded[id] = cues
    }

    func remove(_ id: UUID) {
        jobs[id]?.cancel()
        loaded[id] = nil
        try? FileManager.default.removeItem(at: Self.file(id))
        missing.insert(id)
    }

    /// Yeni inen bölüm için: önce yayının kendi metni, yoksa cihazda üret.
    func prepare(_ id: UUID, episode: Episode) async {
        if let address = episode.transcript, let url = URL(string: PodcastService.secure(address)),
           let (data, response) = try? await URLSession.shared.data(from: url), (response as? HTTPURLResponse)?.statusCode == 200 {
            let cues = Self.parse(data)
            if !cues.isEmpty { return save(cues, for: id) }
        }
        create(id, language: episode.language, quiet: true)
    }

    /// Şarkı sözünü bir kez arar; bulunan söz cihazda saklanır.
    func findLyrics(_ item: MediaItem, again: Bool = false) async {
        guard cues(item.id).isEmpty, !searching.contains(item.id), again || lyricProblem[item.id] == nil else { return }
        searching.insert(item.id)
        lyricProblem[item.id] = nil
        defer { searching.remove(item.id) }
        do {
            let found = try await Lyrics.find(title: item.title, artist: item.artist, album: item.album, duration: item.duration,
                                              file: item.service == nil ? Library.shared.url(item) : nil)
            if found.isEmpty { lyricProblem[item.id] = "Bu şarkının sözü bulunamadı." }
            else if Library.shared.item(item.id) != nil { save(found, for: item.id) }
        } catch {
            // Şarkı değişince arama iptal olur; geri dönünce yeniden denensin.
            if !(error is CancellationError), (error as? URLError)?.code != .cancelled { lyricProblem[item.id] = error.localizedDescription }
        }
    }

    /// `quiet`: kendiliğinden başlayan işte hata penceresi çıkmasın.
    func create(_ id: UUID, language: String?, quiet: Bool = false) {
        guard Self.canCreate, progress[id] == nil, let item = Library.shared.item(id), item.service == nil, item.stream == nil else { return }
        progress[id] = 0
        let url = Library.shared.url(item)
        let previous = last
        let job = Task {
            // Aynı anda tek bölüm: işlemci ve pil için.
            await previous?.value
            defer {
                progress[id] = nil
                jobs[id] = nil
            }
            guard !Task.isCancelled, #available(iOS 26, *) else { return }
            do {
                let cues = try await SpeechToText.cues(url, language: language ?? Locale.preferredLanguages.first ?? "tr") { share in
                    if self.progress[id] != nil { self.progress[id] = share }
                }
                if cues.isEmpty { throw RemoteFailure("Kayıtta konuşma bulunamadı.") }
                if Library.shared.item(id) != nil { save(cues, for: id) }
            } catch {
                if !quiet, !Task.isCancelled { Library.shared.message = "Altyazı hazırlanamadı. \(error.localizedDescription)" }
            }
        }
        jobs[id] = job
        last = job
    }

    func cancel(_ id: UUID) { jobs[id]?.cancel() }

    // MARK: VTT, SRT ve JSON

    nonisolated static func parse(_ data: Data) -> [Cue] {
        if let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let parts = json["segments"] as? [[String: Any]] {
            return join(parts.compactMap {
                guard let start = $0["startTime"] as? Double, let text = $0["body"] as? String else { return nil }
                return Cue(start: start, end: $0["endTime"] as? Double ?? start + 3, text: text)
            })
        }
        let text = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var cues: [Cue] = []
        for block in text.components(separatedBy: "\n\n") {
            let lines = block.split(separator: "\n").map(String.init)
            guard let row = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let times = lines[row].components(separatedBy: "-->")
            guard let start = seconds(times[0]), let end = seconds(times[1]) else { continue }
            let words = lines[(row + 1)...].joined(separator: " ")
                .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&nbsp;", with: " ")
                .trimmingCharacters(in: .whitespaces)
            if !words.isEmpty { cues.append(Cue(start: start, end: end, text: words)) }
        }
        return join(cues)
    }

    nonisolated private static func seconds(_ text: String) -> Double? {
        guard let clock = text.split(separator: " ").first else { return nil }
        let parts = clock.replacingOccurrences(of: ",", with: ".").split(separator: ":").map { Double($0) }
        guard parts.count >= 2, !parts.contains(where: { $0 == nil }) else { return nil }
        return parts.reduce(0.0) { $0 * 60 + ($1 ?? 0) }
    }

    /// Kelime kelime gelen metni okunur satırlara toplar.
    nonisolated static func join(_ cues: [Cue]) -> [Cue] {
        var lines: [Cue] = []
        for cue in cues.sorted(by: { $0.start < $1.start }) {
            let text = cue.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if let old = lines.last, old.text.count + text.count < 90, cue.start - old.end < 1.2, cue.end - old.start < 8,
               !(old.text.count > 30 && ".?!…".contains(old.text.last ?? " ")) {
                lines[lines.count - 1].text += " " + text
                lines[lines.count - 1].end = max(old.end, cue.end)
            } else {
                lines.append(Cue(start: cue.start, end: cue.end, text: text))
            }
        }
        return lines
    }
}

@available(iOS 26, *)
private enum SpeechToText {
    static func cues(_ url: URL, language: String, progress: @escaping @MainActor (Double) -> Void) async throws -> [Cue] {
        let wanted = Locale(identifier: language)
        if SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: wanted) {
            let module = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
            return try await run(url, module, module.results, progress) { ($0.text, $0.range) }
        }
        if let locale = await DictationTranscriber.supportedLocale(equivalentTo: wanted) {
            let module = DictationTranscriber(locale: locale, contentHints: [], transcriptionOptions: [.punctuation], reportingOptions: [],
                                              attributeOptions: [.audioTimeRange])
            return try await run(url, module, module.results, progress) { ($0.text, $0.range) }
        }
        throw RemoteFailure("Bu dil cihazda desteklenmiyor.")
    }

    private static func run<Results: AsyncSequence & Sendable>(
        _ url: URL, _ module: any SpeechModule, _ results: Results, _ progress: @escaping @MainActor (Double) -> Void,
        read: @escaping @Sendable (Results.Element) -> (AttributedString, CMTimeRange)
    ) async throws -> [Cue] {
        if let install = try await AssetInventory.assetInstallationRequest(supporting: [module]) { try await install.downloadAndInstall() }
        let file = try AVAudioFile(forReading: url)
        let length = Double(file.length) / file.processingFormat.sampleRate
        let analyzer = SpeechAnalyzer(modules: [module])
        let reader = Task {
            var words: [Cue] = []
            for try await result in results {
                let (text, range) = read(result)
                for part in text.runs {
                    let place = part.audioTimeRange ?? range
                    words.append(Cue(start: place.start.seconds, end: place.end.seconds, text: String(text[part.range].characters)))
                }
                if length > 0 { await progress(min(1, range.end.seconds / length)) }
            }
            return words
        }
        do {
            try await withTaskCancellationHandler {
                if let end = try await analyzer.analyzeSequence(from: file) {
                    try await analyzer.finalizeAndFinish(through: end)
                } else {
                    await analyzer.cancelAndFinishNow()
                }
            } onCancel: {
                Task { await analyzer.cancelAndFinishNow() }
            }
        } catch {
            reader.cancel()
            throw error
        }
        return Subtitles.join(try await reader.value)
    }
}

/// Oynatıcıda akan metin; satıra dokununca oraya gider.
struct SubtitleList: View {
    @Environment(Player.self) private var player
    @Environment(Subtitles.self) private var subtitles
    let item: MediaItem

    var body: some View {
        let cues = subtitles.cues(item.id)
        if cues.isEmpty {
            if item.kind == .music { LyricsEmpty(item: item) } else { SubtitleEmpty(item: item) }
        } else {
            let timed = cues[0].start >= 0
            let now = timed ? cues.lastIndex { $0.start <= player.time + 0.2 } : nil
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        ForEach(cues.indices, id: \.self) { i in
                            Button { player.seek(to: cues[i].start) } label: {
                                Text(cues[i].text).font(.title3.weight(.semibold)).multilineTextAlignment(.leading)
                                    .opacity(i == now || !timed ? 1 : 0.45)
                                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).allowsHitTesting(timed).id(i)
                        }
                    }
                    .padding(.vertical, 40)
                }
                .scrollIndicators(.hidden)
                .onChange(of: now, initial: true) { _, now in
                    if let now { withAnimation(.easeInOut(duration: 0.4)) { reader.scrollTo(now, anchor: .center) } }
                }
            }
        }
    }
}

/// Videonun altındaki tek satır.
struct SubtitleLine: View {
    @Environment(Player.self) private var player
    @Environment(Subtitles.self) private var subtitles
    let item: MediaItem

    var body: some View {
        let cues = subtitles.cues(item.id)
        if cues.isEmpty {
            SubtitleEmpty(item: item)
        } else {
            let now = cues.last { $0.start <= player.time + 0.2 }
            Text(now.map { player.time < $0.end + 1.5 ? $0.text : "" } ?? "")
                .font(.title3.weight(.semibold)).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 84, alignment: .top).padding(.horizontal, 20)
        }
    }
}

private struct LyricsEmpty: View {
    @Environment(Subtitles.self) private var subtitles
    let item: MediaItem

    var body: some View {
        VStack(spacing: 14) {
            if let problem = subtitles.lyricProblem[item.id] {
                Text(problem).font(.headline)
                Button("Yeniden ara") { Task { await subtitles.findLyrics(item, again: true) } }.buttonStyle(.bordered)
            } else {
                ProgressView("Sözler aranıyor")
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: item.id) { await subtitles.findLyrics(item) }
    }
}

private struct SubtitleEmpty: View {
    @Environment(Subtitles.self) private var subtitles
    let item: MediaItem

    var body: some View {
        VStack(spacing: 14) {
            if let share = subtitles.progress[item.id] {
                ProgressView(value: share) { Text("Altyazı hazırlanıyor, %\(Int(share * 100))") }.frame(maxWidth: 280)
                Text("T-Music açık kalsın.").font(.subheadline).opacity(0.8)
                Button("Durdur") { subtitles.cancel(item.id) }
            } else if item.stream != nil {
                Text("Yayıncı bu videoya altyazı koymamış.").font(.headline)
            } else if Subtitles.canCreate {
                Text("Bu bölümün altyazısı yok").font(.headline)
                Menu("Altyazı hazırla") {
                    Button("Konuşma İngilizce") { subtitles.create(item.id, language: "en-US") }
                    Button("Konuşma Türkçe") { subtitles.create(item.id, language: "tr-TR") }
                    Button("Konuşma Almanca") { subtitles.create(item.id, language: "de-DE") }
                }
                .buttonStyle(.bordered)
            } else {
                Text("Altyazı hazırlamak için iOS 26 veya üstü gerekir.")
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
