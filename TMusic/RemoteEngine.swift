import AVFoundation
import MediaPlayer
import StoreKit
import UIKit

/// Şarkıyı T-Music'in yerine çalan servis.
enum StreamService: String, Codable, Identifiable {
    case apple, spotify
    var id: String { rawValue }
    var title: String { self == .apple ? "Apple Music" : "Spotify" }
    var icon: String { self == .apple ? "cloud" : "dot.radiowaves.left.and.right" }

    func link(_ id: String) -> URL? {
        URL(string: self == .apple ? "https://music.apple.com/song/\(id)" : "https://open.spotify.com/track/\(id)")
    }
}

struct RemoteState {
    var playing = false
    var stopped = false
    var time: Double = 0
    var duration: Double = 0
    var song: String?
    var index: Int?
}

struct RemoteFailure: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

@MainActor protocol RemoteEngine: AnyObject {
    /// Çalma başlayınca döner.
    func start(_ songs: [String], at song: String, from seconds: Double, repeating: Player.Repeat) async throws
    func play()
    func pause()
    func seek(to seconds: Double)
    func setRepeat(_ mode: Player.Repeat)
    /// Bilinen son durum; henüz yoksa nil.
    func state() -> RemoteState?
}

@MainActor final class AppleEngine: RemoteEngine {
    private lazy var player = MPMusicPlayerController.applicationQueuePlayer

    func start(_ songs: [String], at song: String, from seconds: Double, repeating: Player.Repeat) async throws {
        guard await MPMediaLibrary.requestAuthorization() == .authorized else {
            throw RemoteFailure("Ayarlar’da T-Music için Medya ve Apple Music iznini aç.")
        }
        let queue = MPMusicPlayerStoreQueueDescriptor(storeIDs: songs)
        queue.startItemID = song
        if seconds > 0 { queue.setStartTime(seconds, forItemWithStoreID: song) }
        player.shuffleMode = .off
        setRepeat(repeating)
        player.setQueue(with: queue)
        if let problem = await prepare() {
            throw RemoteFailure(await Self.subscribed() ? problem : "Bu cihazdaki Apple hesabında etkin bir Apple Music aboneliği görünmüyor.")
        }
        try Task.checkCancellation()
        player.play()
    }

    /// Hata metni ya da nil. Sistem hiç yanıt vermezse de sonuçlanır.
    private func prepare() async -> String? {
        let once = Once<String?>()
        player.prepareToPlay { @Sendable error in once.finish(error?.localizedDescription) }
        let timer = Task {
            try await Task.sleep(for: .seconds(20))
            once.finish("Apple Music yanıt vermedi. İnternet bağlantını kontrol et.")
        }
        defer { timer.cancel() }
        return await once.value()
    }

    private static func subscribed() async -> Bool {
        await withCheckedContinuation { result in
            SKCloudServiceController().requestCapabilities { @Sendable capabilities, error in
                // Öğrenilemediyse aboneliği suçlama.
                result.resume(returning: error != nil || capabilities.contains(.musicCatalogPlayback))
            }
        }
    }

    func play() { player.play() }
    func pause() { player.pause() }
    func seek(to seconds: Double) { player.currentPlaybackTime = seconds }
    func setRepeat(_ mode: Player.Repeat) { player.repeatMode = mode == .one ? .one : mode == .all ? .all : .none }

    func state() -> RemoteState? {
        let mode = player.playbackState
        let now = player.currentPlaybackTime
        let item = player.nowPlayingItem
        let place = player.indexOfNowPlayingItem
        return RemoteState(playing: mode == .playing || mode == .seekingForward || mode == .seekingBackward,
                           stopped: mode == .stopped, time: now.isFinite ? now : 0, duration: item?.playbackDuration ?? 0,
                           song: item?.playbackStoreID, index: item == nil || place == NSNotFound ? nil : place)
    }
}

/// Tek kez sonuçlanan bekleme; ilk gelen kazanır.
final class Once<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Value?
    private var done = false
    private var waiting: CheckedContinuation<Value, Never>?

    func finish(_ value: Value) {
        lock.lock()
        guard !done else { return lock.unlock() }
        done = true
        result = value
        let waiter = waiting
        waiting = nil
        lock.unlock()
        waiter?.resume(returning: value)
    }

    func value() async -> Value {
        await withCheckedContinuation { continuation in
            lock.lock()
            if done, let result {
                lock.unlock()
                continuation.resume(returning: result)
            } else {
                waiting = continuation
                lock.unlock()
            }
        }
    }
}

/// Spotify uygulamasına uzaktan kumanda eder; sesi Spotify çalar.
@MainActor final class SpotifyEngine: RemoteEngine {
    private var device: String?
    private var known: RemoteState?
    private var knownAt = Date()
    /// Komuttan önce sorulmuş eski yanıtlar yok sayılır.
    private var command = 0
    private var asking = false
    private var askedAt = Date.distantPast

    func start(_ songs: [String], at song: String, from seconds: Double, repeating: Player.Repeat) async throws {
        known = nil
        command += 1
        // Spotify öne gelirken de komut gönderebilelim.
        let background = UIApplication.shared.beginBackgroundTask()
        defer { UIApplication.shared.endBackgroundTask(background) }
        let body: [String: Any] = ["uris": songs.map { "spotify:track:\($0)" }, "offset": ["uri": "spotify:track:\(song)"],
                                   "position_ms": Int(seconds * 1000)]
        var opened = false
        var target = try await find()
        while true {
            if let id = target {
                do {
                    try await Spotify.shared.send("PUT", "me/player/play", ["device_id": id], body)
                    device = id
                    // Uyuyan Spotify komutu kabul edip çalmayabiliyor.
                    try await Task.sleep(for: .seconds(1.5))
                    if opened { break }
                    if try await Spotify.shared.get("me/player")["is_playing"] as? Bool == true { break }
                } catch let error as Spotify.Problem where error.status == 404 || error.status >= 500 {
                    // Cihaz listede ama Spotify uyumuş.
                    if opened { throw error }
                }
            }
            if !opened {
                opened = true
                guard await UIApplication.shared.open(URL(string: "spotify:")!) else {
                    throw RemoteFailure("Spotify uygulaması yüklü değil. App Store’dan yükleyip aynı hesapla giriş yap.")
                }
            }
            target = nil
            for _ in 0..<20 where target == nil {
                try await Task.sleep(for: .seconds(1))
                target = try await find()
            }
            if target == nil { throw RemoteFailure("Bu cihazdaki Spotify bulunamadı. Spotify’da herhangi bir şarkıyı başlatıp yeniden dene.") }
        }
        try Task.checkCancellation()
        known = RemoteState(playing: true, time: seconds, song: song)
        knownAt = Date()
        askedAt = Date()
        try? await Spotify.shared.send("PUT", "me/player/shuffle", query(["state": "false"]))
        setRepeat(repeating)
    }

    /// Yanlış odadaki hoparlörde çalmasın diye yalnızca bu tür cihazı seçer.
    private func find() async throws -> String? {
        let page = try await Spotify.shared.get("me/player/devices")
        let mine = UIDevice.current.userInterfaceIdiom == .pad ? "tablet" : "smartphone"
        let devices = (page["devices"] as? [[String: Any]] ?? []).filter { $0["is_restricted"] as? Bool != true }
        let matches = devices.filter { ($0["type"] as? String)?.lowercased() == mine }
        let best = matches.first { $0["name"] as? String == UIDevice.current.name } ?? matches.first { $0["is_active"] as? Bool == true } ?? matches.first
        return best?["id"] as? String
    }

    private func query(_ extra: [String: String]) -> [String: String] {
        var all = extra
        all["device_id"] = device
        return all
    }

    private func order(_ path: String, _ extra: [String: String] = [:], quiet: Bool = false, _ change: (inout RemoteState) -> Void) {
        command += 1
        if var now = state(asking: false) {
            change(&now)
            known = now
            knownAt = Date()
        }
        askedAt = Date()
        let query = query(extra)
        Task {
            do { try await Spotify.shared.send("PUT", path, query) } catch {
                if !quiet { Library.shared.message = error.localizedDescription }
            }
        }
    }

    func play() { order("me/player/play") { $0.playing = true } }
    func pause() { order("me/player/pause", quiet: true) { $0.playing = false } }
    func seek(to seconds: Double) { order("me/player/seek", ["position_ms": String(Int(seconds * 1000))]) { $0.time = seconds } }
    func setRepeat(_ mode: Player.Repeat) {
        let query = query(["state": mode == .one ? "track" : mode == .all ? "context" : "off"])
        Task { try? await Spotify.shared.send("PUT", "me/player/repeat", query) }
    }

    func state() -> RemoteState? { state(asking: true) }

    private func state(asking wanted: Bool) -> RemoteState? {
        if wanted, !asking, Date().timeIntervalSince(askedAt) > 2 { ask() }
        guard var now = known else { return nil }
        if now.playing {
            now.time += Date().timeIntervalSince(knownAt)
            if now.duration > 0 { now.time = min(now.time, now.duration) }
        }
        return now
    }

    private func ask() {
        asking = true
        let before = command
        Task {
            defer {
                asking = false
                askedAt = Date()
            }
            guard let page = try? await Spotify.shared.get("me/player"), before == command else { return }
            let track = page["item"] as? [String: Any]
            let original = (track?["linked_from"] as? [String: Any])?["id"] as? String
            known = RemoteState(playing: page["is_playing"] as? Bool ?? false, stopped: track == nil,
                                time: (page["progress_ms"] as? Double ?? 0) / 1000,
                                duration: (track?["duration_ms"] as? Double ?? 0) / 1000, song: original ?? track?["id"] as? String)
            knownAt = Date()
        }
    }
}
