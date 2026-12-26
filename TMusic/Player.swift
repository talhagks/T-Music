import AVFoundation
import MediaPlayer
import Observation
import StoreKit

@MainActor @Observable
final class Player {
    static let shared = Player()

    enum Repeat: Int { case off, all, one }
    enum Sleep: Equatable { case off, endOfItem, at(Date) }

    private(set) var currentID: UUID?
    private(set) var queue: [UUID] = []
    private(set) var isPlaying = false
    private(set) var time: Double = 0
    private(set) var duration: Double = 0
    private(set) var shuffle = UserDefaults.standard.bool(forKey: "shuffle")
    private(set) var repeatMode = Repeat(rawValue: UserDefaults.standard.integer(forKey: "repeat")) ?? .off
    /// Podcast hızı. Müzik hep normal hızda çalar.
    private(set) var speed = UserDefaults.standard.object(forKey: "speed") as? Float ?? 1
    var sleep: Sleep = .off
    var showPlayer = false
    /// Sıra bir albümden mi geldi; pikapta iğne bütün albüm boyunca ilerler.
    private(set) var fromAlbum = false
    /// Oynatıcıda kapak yerine pikap gösterilsin mi.
    var vinyl = false

    @ObservationIgnored let av = AVPlayer()
    @ObservationIgnored private var original: [UUID] = []
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?
    @ObservationIgnored private var lastSave = Date.distantPast
    @ObservationIgnored private var seeking = 0
    @ObservationIgnored private var resumeAfterInterruption = false

    // Apple Music parçalarını sistem oynatıcısı çalar.
    @ObservationIgnored private lazy var apple = MPMusicPlayerController.applicationQueuePlayer
    @ObservationIgnored private var onApple = false
    @ObservationIgnored private var appleReady = false
    @ObservationIgnored private var appleStarting = false
    @ObservationIgnored private var appleRequest = 0
    @ObservationIgnored private var appleRun: [UUID] = []
    @ObservationIgnored private var appleTimer: Timer?

    private var library: Library { .shared }
    var current: MediaItem? { library.item(currentID) }
    private var index: Int? { currentID.flatMap { queue.firstIndex(of: $0) } }
    var upNext: [MediaItem] {
        guard let index else { return [] }
        return queue.dropFirst(index + 1).compactMap { library.item($0) }
    }

    private init() {
        // Uygulama arka plana geçince videoların sesi sürsün.
        av.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)

        statusObservation = av.observe(\.timeControlStatus) { [weak self] _, _ in
            Task { @MainActor in
                guard let self, !self.onApple else { return }
                self.isPlaying = self.av.timeControlStatus != .paused
                if !self.isPlaying { self.savePosition() }
                self.updateNowPlaying()
            }
        }
        _ = av.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 2), queue: .main) { [weak self] now in
            MainActor.assumeIsolated { self?.tick(now.seconds) }
        }
        let center = NotificationCenter.default
        _ = center.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
            let ended = note.object as? AVPlayerItem
            MainActor.assumeIsolated {
                guard let self, ended === self.av.currentItem else { return }
                self.itemEnded()
            }
        }
        _ = center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            MainActor.assumeIsolated { self?.interrupted(type: type, options: options) }
        }
        setUpRemote()
    }

    // MARK: Çalma

    func play(_ item: MediaItem, from list: [MediaItem], album: Bool = false) {
        fromAlbum = album
        vinyl = album
        original = list.map(\.id)
        queue = original
        if shuffle { queue = [item.id] + original.filter { $0 != item.id }.shuffled() }
        load(item.id)
    }

    /// Karta dokunma: çalmıyorsa başlatır; podcast'te ya da zaten çalan parçada oynatıcıyı açar.
    func open(_ item: MediaItem, from list: [MediaItem]) {
        let wasCurrent = currentID == item.id
        if !wasCurrent { play(item, from: list) }
        if wasCurrent || item.kind == .podcast { showPlayer = true }
    }

    func playAll(_ list: [MediaItem], shuffled: Bool, album: Bool = false) {
        setShuffle(shuffled)
        guard let first = shuffled ? list.randomElement() : list.first else { return }
        play(first, from: list, album: album)
        if album { showPlayer = true }
    }

    /// İğnenin plaktaki yeri, 0 (dış) ... 1 (iç).
    var recordProgress: Double {
        let now = duration > 0 ? min(1, time / duration) : 0
        guard fromAlbum, let index else { return now }
        let lengths = queueLengths
        let total = lengths.reduce(0, +)
        guard total > 0 else { return now }
        return min(1, (lengths[..<index].reduce(0, +) + lengths[index] * now) / total)
    }

    /// Plakta parça aralarının yeri.
    var recordGaps: [Double] {
        guard fromAlbum, queue.count > 1 else { return [] }
        let lengths = queueLengths
        let total = lengths.reduce(0, +)
        guard total > 0 else { return [] }
        var sum = 0.0
        return lengths.dropLast().map { sum += $0; return sum / total }
    }

    private var queueLengths: [Double] { queue.map { library.item($0)?.duration ?? 0 } }

    func jump(to id: UUID) { load(id) }

    func playNext(_ item: MediaItem) {
        guard item.id != currentID else { return }
        guard currentID != nil else { return play(item, from: [item]) }
        queue.removeAll { $0 == item.id }
        original.removeAll { $0 == item.id }
        queue.insert(item.id, at: (index ?? -1) + 1)
        let place = original.firstIndex { $0 == currentID }.map { $0 + 1 } ?? original.endIndex
        original.insert(item.id, at: place)
        requeueApple()
    }

    private func load(_ id: UUID, autoplay: Bool = true) {
        savePosition()
        guard let item = library.item(id) else { return }
        currentID = id
        duration = item.duration
        if item.apple != nil {
            av.replaceCurrentItem(with: nil)
            library.update(id) { $0.lastPlayed = Date() }
            time = 0
            startApple(autoplay: autoplay)
            return
        }
        stopApple()
        let media = AVPlayerItem(url: library.url(item))
        media.audioTimePitchAlgorithm = .timeDomain
        av.replaceCurrentItem(with: media)
        let start = item.inProgress ? item.position : 0
        time = start
        if start > 0 { seek(to: start) }
        library.update(id) {
            $0.lastPlayed = Date()
            $0.finished = false
        }
        av.defaultRate = item.kind == .podcast ? speed : 1
        updateCommands()
        if autoplay { resume() } else { av.pause() }
        updateNowPlaying()
    }

    func resume() {
        guard currentID != nil else { return }
        if onApple {
            if duration > 0, time >= duration - 0.5 {
                time = 0
                appleReady = false
            }
            if appleReady {
                apple.play()
                isPlaying = true
            } else {
                startApple(from: time)
            }
            return
        }
        do {
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            library.message = "Ses başlatılamadı: \(error.localizedDescription)"
        }
        // Sona gelmiş parçada oynat'a basılırsa baştan başla.
        if duration > 0, time >= duration - 0.5 {
            seek(to: 0)
            if let currentID { library.update(currentID) { $0.finished = false } }
        }
        av.play()
    }

    func pause() {
        guard onApple else { return av.pause() }
        if appleStarting {
            appleRequest += 1
            appleStarting = false
        }
        if appleReady { apple.pause() }
        isPlaying = false
    }

    func toggle() { isPlaying ? pause() : resume() }

    func next() {
        guard let index else { return }
        if index + 1 < queue.count {
            load(queue[index + 1])
        } else if repeatMode == .all, let first = queue.first {
            load(first)
        }
    }

    func previous() {
        guard let index else { return }
        if time > 4 || index == 0 { seek(to: 0) } else { load(queue[index - 1]) }
    }

    func seek(to seconds: Double) {
        let target = max(0, duration > 0 ? min(seconds, duration) : seconds)
        time = target
        if onApple {
            if appleReady { apple.currentPlaybackTime = target }
            return
        }
        seeking += 1
        av.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                self?.seeking -= 1
                self?.updateNowPlaying()
            }
        }
    }

    func skip(_ seconds: Double) { seek(to: time + seconds) }

    func remove(_ id: UUID) {
        let following = upNext.first?.id
        let wasPlaying = isPlaying
        if id == currentID {
            currentID = nil
            stopApple()
            av.replaceCurrentItem(with: nil)
            time = 0
            duration = 0
        }
        queue.removeAll { $0 == id }
        original.removeAll { $0 == id }
        guard currentID == nil else { return requeueApple() }
        if let following { load(following, autoplay: wasPlaying) } else {
            showPlayer = false
            updateNowPlaying()
        }
    }

    // MARK: Ayarlar

    func setShuffle(_ on: Bool) {
        shuffle = on
        UserDefaults.standard.set(on, forKey: "shuffle")
        guard let currentID else { return }
        queue = on ? [currentID] + original.filter { $0 != currentID }.shuffled() : original
        requeueApple()
    }

    func cycleRepeat() {
        repeatMode = Repeat(rawValue: (repeatMode.rawValue + 1) % 3) ?? .off
        UserDefaults.standard.set(repeatMode.rawValue, forKey: "repeat")
        if onApple, appleReady { apple.repeatMode = appleRepeat }
    }

    func setSpeed(_ value: Float) {
        speed = value
        UserDefaults.standard.set(value, forKey: "speed")
        applySpeed()
    }

    /// Hız ya da parçanın bölümü (müzik/podcast) değişince çağrılır.
    func applySpeed() {
        guard !onApple else { return }
        let rate = current?.kind == .podcast ? speed : 1
        av.defaultRate = rate
        if isPlaying { av.rate = rate }
        updateCommands()
        updateNowPlaying()
    }

    // MARK: Olaylar

    private func tick(_ now: Double) {
        guard !onApple, currentID != nil, seeking == 0, now.isFinite else { return }
        time = now
        if let exact = av.currentItem?.duration.seconds, exact.isFinite, exact > 0 { duration = exact }
        if case .at(let date) = sleep, date <= Date() {
            sleep = .off
            pause()
        }
        if isPlaying, Date().timeIntervalSince(lastSave) > 10 { savePosition() }
    }

    func savePosition() {
        lastSave = Date()
        guard let item = current, item.kind == .podcast, !item.finished, abs(item.position - time) > 0.5 else { return }
        library.update(item.id) { $0.position = time }
    }

    private func itemEnded() {
        if let item = current, item.kind == .podcast {
            library.update(item.id) {
                $0.finished = true
                $0.position = 0
            }
        }
        if sleep == .endOfItem {
            sleep = .off
            time = duration
            pause()
        } else if repeatMode == .one, let currentID {
            load(currentID)
        } else if let index, index + 1 < queue.count || repeatMode == .all {
            next()
        } else {
            time = duration
        }
    }

    // MARK: Apple Music

    private var appleRepeat: MPMusicRepeatMode {
        switch repeatMode {
        case .one: .one
        case .all where appleRun.count == queue.count: .all
        default: .none
        }
    }

    /// Sıradaki art arda gelen Apple Music parçalarını sisteme verir; ekran kapalıyken de sıra ilerler.
    private func startApple(from start: Double = 0, autoplay: Bool = true) {
        guard let index, let song = current?.apple else { return }
        let hadQueue = onApple && appleReady
        onApple = true
        appleReady = false
        appleRequest += 1
        let request = appleRequest
        time = start
        updateCommands()
        updateNowPlaying()
        if hadQueue { apple.pause() }
        guard autoplay else {
            appleStarting = false
            isPlaying = false
            return
        }
        appleStarting = true
        isPlaying = true
        var first = index, last = index
        while first > 0, index - first < 50, library.item(queue[first - 1])?.apple != nil { first -= 1 }
        while last + 1 < queue.count, last - index < 200, library.item(queue[last + 1])?.apple != nil { last += 1 }
        appleRun = Array(queue[first...last])
        let songs = appleRun.compactMap { library.item($0)?.apple }

        Task {
            let permission = await MPMediaLibrary.requestAuthorization()
            guard request == appleRequest else { return }
            guard permission == .authorized else {
                return appleFailed("Ayarlar’da T-Music için Medya ve Apple Music iznini aç.")
            }
            // Ses artık sistemden gelecek.
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            let descriptor = MPMusicPlayerStoreQueueDescriptor(storeIDs: songs)
            descriptor.startItemID = song
            if start > 0 { descriptor.setStartTime(start, forItemWithStoreID: song) }
            apple.shuffleMode = .off
            apple.repeatMode = appleRepeat
            apple.setQueue(with: descriptor)
            apple.prepareToPlay { @Sendable error in
                let problem = error?.localizedDescription
                Task { @MainActor in Player.shared.applePrepared(request, problem) }
            }
            try? await Task.sleep(for: .seconds(25))
            if request == appleRequest, appleStarting { appleFailed("Apple Music yanıt vermedi. İnternet bağlantını kontrol et.") }
        }
    }

    private func applePrepared(_ request: Int, _ problem: String?) {
        guard request == appleRequest, appleStarting else { return }
        if let problem {
            Task {
                let subscribed = await Self.canPlayAppleMusic()
                guard request == appleRequest else { return }
                appleFailed(subscribed ? problem : "Bu cihazdaki Apple hesabında etkin bir Apple Music aboneliği görünmüyor.")
            }
            return
        }
        appleReady = true
        appleStarting = false
        apple.play()
        appleTimer?.invalidate()
        appleTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
            MainActor.assumeIsolated { Player.shared.appleTick() }
        }
    }

    private func appleFailed(_ reason: String) {
        appleRequest += 1
        appleStarting = false
        appleReady = false
        isPlaying = false
        library.message = "Apple Music’ten çalınamadı. " + reason
    }

    private static func canPlayAppleMusic() async -> Bool {
        await withCheckedContinuation { result in
            SKCloudServiceController().requestCapabilities { @Sendable capabilities, error in
                // Öğrenilemediyse aboneliği suçlama.
                result.resume(returning: error != nil || capabilities.contains(.musicCatalogPlayback))
            }
        }
    }

    private func appleTick() {
        guard onApple, appleReady else { return }
        let playing = apple.playbackState == .playing || apple.playbackState == .seekingForward || apple.playbackState == .seekingBackward
        let now = apple.currentPlaybackTime
        // Sıra bitince sistem durur ve başa döner.
        if isPlaying, !playing, currentID == appleRun.last, duration > 0, time >= duration - 4,
           apple.playbackState == .stopped || !now.isFinite || now < 1 {
            isPlaying = false
            appleReady = false
            return itemEnded()
        }
        let place = apple.indexOfNowPlayingItem
        let playingID = apple.nowPlayingItem?.playbackStoreID
        let match = appleRun.first { library.item($0)?.apple == playingID }
            ?? (appleRun.indices.contains(place) ? appleRun[place] : nil)
        if playing, let match, match != currentID, let item = library.item(match) {
            currentID = match
            duration = item.duration
            library.update(match) { $0.lastPlayed = Date() }
        }
        isPlaying = playing
        if now.isFinite { time = now }
        if let exact = apple.nowPlayingItem?.playbackDuration, exact > 0 { duration = exact }
        if case .at(let date) = sleep, date <= Date() {
            sleep = .off
            pause()
        }
    }

    private func requeueApple() {
        guard onApple, currentID != nil else { return }
        startApple(from: time, autoplay: isPlaying)
    }

    private func stopApple() {
        guard onApple else { return }
        appleRequest += 1
        if appleReady || appleStarting { apple.stop() }
        onApple = false
        appleReady = false
        appleStarting = false
        appleTimer?.invalidate()
        appleTimer = nil
        isPlaying = false
    }

    private func interrupted(type: UInt?, options: UInt) {
        guard !onApple else { return }
        switch type.flatMap(AVAudioSession.InterruptionType.init) {
        case .began:
            resumeAfterInterruption = isPlaying
        case .ended:
            if resumeAfterInterruption, AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume) { resume() }
            resumeAfterInterruption = false
        default: break
        }
    }

    // MARK: Kilit ekranı ve kulaklık

    private func setUpRemote() {
        let remote = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ action: @escaping @MainActor (Player) -> Void) {
            _ = command.addTarget { _ in
                Task { @MainActor in action(Player.shared) }
                return .success
            }
        }
        on(remote.playCommand) { $0.resume() }
        on(remote.pauseCommand) { $0.pause() }
        on(remote.togglePlayPauseCommand) { $0.toggle() }
        on(remote.nextTrackCommand) { $0.next() }
        on(remote.previousTrackCommand) { $0.previous() }
        remote.skipForwardCommand.preferredIntervals = [30]
        remote.skipBackwardCommand.preferredIntervals = [15]
        on(remote.skipForwardCommand) { $0.skip(30) }
        on(remote.skipBackwardCommand) { $0.skip(-15) }
        _ = remote.changePlaybackPositionCommand.addTarget { event in
            guard let position = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return .commandFailed }
            Task { @MainActor in Player.shared.seek(to: position) }
            return .success
        }
    }

    private func updateCommands() {
        let podcast = current?.kind == .podcast
        let remote = MPRemoteCommandCenter.shared()
        remote.skipForwardCommand.isEnabled = podcast
        remote.skipBackwardCommand.isEnabled = podcast
        remote.nextTrackCommand.isEnabled = !podcast
        remote.previousTrackCommand.isEnabled = !podcast
    }

    func updateNowPlaying() {
        // Apple Music çalarken kilit ekranını sistem yönetir.
        guard let item = current, !onApple else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: item.title,
            MPMediaItemPropertyArtist: item.artist,
            MPMediaItemPropertyAlbumTitle: item.album,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: time,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(av.defaultRate) : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(av.defaultRate),
        ]
        if let image = library.art(item) { info[MPMediaItemPropertyArtwork] = Self.artwork(image) }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    /// Sistem bu bloğu arka plan kuyruğunda çağırır; ana aktöre bağlı olmamalı.
    nonisolated private static func artwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }
}
