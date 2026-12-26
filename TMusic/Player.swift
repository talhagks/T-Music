import AVFoundation
import MediaPlayer
import Observation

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
    @ObservationIgnored private var streamObservation: NSKeyValueObservation?
    @ObservationIgnored private var lastSave = Date.distantPast
    @ObservationIgnored private var seeking = 0
    @ObservationIgnored private var resumeAfterInterruption = false

    // Apple Music ve Spotify parçalarını başka uygulama çalar, burası kumanda eder.
    @ObservationIgnored private let engines: [StreamService: RemoteEngine] = [.apple: AppleEngine(), .spotify: SpotifyEngine()]
    @ObservationIgnored private var remote: RemoteEngine?
    @ObservationIgnored private var remoteReady = false
    @ObservationIgnored private var remoteStart: Task<Void, Never>?
    @ObservationIgnored private var remoteRun: [UUID] = []
    /// Servis aynı şarkıyı başka kimlikle bildirebiliyor.
    @ObservationIgnored private var remoteAliases: [String: UUID] = [:]
    @ObservationIgnored private var remoteTimer: Timer?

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
                guard let self, self.remote == nil else { return }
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
        requeueRemote()
    }

    private func load(_ id: UUID, autoplay: Bool = true) {
        savePosition()
        guard let item = library.item(id) else { return }
        currentID = id
        duration = item.duration
        if item.service != nil {
            av.replaceCurrentItem(with: nil)
            library.update(id) { $0.lastPlayed = Date() }
            startRemote(autoplay: autoplay)
            return
        }
        stopRemote()
        let media = AVPlayerItem(url: library.url(item))
        media.audioTimePitchAlgorithm = .timeDomain
        streamObservation = item.stream == nil ? nil : media.observe(\.status) { [weak self] media, _ in
            guard media.status == .failed else { return }
            let reason = media.error?.localizedDescription ?? ""
            Task { @MainActor in
                guard let self, self.currentID == id else { return }
                self.av.pause()
                self.library.message = "Video açılamadı. \(reason)"
            }
        }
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
        if let remote {
            if remoteReady, duration <= 0 || time < duration - 0.5 {
                remote.play()
                isPlaying = true
            } else {
                startRemote(from: duration > 0 && time >= duration - 0.5 ? 0 : time)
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
        guard let remote else { return av.pause() }
        if remoteStart != nil { endRemote() }
        remote.pause()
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
        if let remote {
            if remoteReady { remote.seek(to: target) }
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
            stopRemote()
            av.replaceCurrentItem(with: nil)
            time = 0
            duration = 0
        }
        queue.removeAll { $0 == id }
        original.removeAll { $0 == id }
        guard currentID == nil else { return requeueRemote() }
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
        requeueRemote()
    }

    func cycleRepeat() {
        repeatMode = Repeat(rawValue: (repeatMode.rawValue + 1) % 3) ?? .off
        UserDefaults.standard.set(repeatMode.rawValue, forKey: "repeat")
        if remoteReady { remote?.setRepeat(remoteRepeat) }
    }

    func setSpeed(_ value: Float) {
        speed = value
        UserDefaults.standard.set(value, forKey: "speed")
        applySpeed()
    }

    /// Hız ya da parçanın bölümü (müzik/podcast) değişince çağrılır.
    func applySpeed() {
        guard remote == nil else { return }
        let rate = current?.kind == .podcast ? speed : 1
        av.defaultRate = rate
        if isPlaying { av.rate = rate }
        updateCommands()
        updateNowPlaying()
    }

    // MARK: Olaylar

    private func tick(_ now: Double) {
        guard remote == nil, currentID != nil, seeking == 0, now.isFinite else { return }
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

    // MARK: Apple Music ve Spotify

    private var remoteRepeat: Repeat { repeatMode == .all && remoteRun.count != queue.count ? .off : repeatMode }

    /// Sıradaki art arda gelen aynı servis parçalarını birlikte verir; ekran kapalıyken de sıra ilerler.
    private func startRemote(from start: Double = 0, autoplay: Bool = true) {
        guard let index, let current, let service = current.service, let song = current.remoteID, let engine = engines[service] else { return }
        stopRemote(unless: autoplay ? engine : nil)
        remote = engine
        time = start
        isPlaying = autoplay
        updateCommands()
        updateNowPlaying()
        guard autoplay else { return }
        var first = index, last = index
        while first > 0, index - first < 50, library.item(queue[first - 1])?.service == service { first -= 1 }
        while last + 1 < queue.count, last - index < 200, library.item(queue[last + 1])?.service == service { last += 1 }
        remoteRun = Array(queue[first...last])
        remoteAliases = [:]
        let songs = remoteRun.compactMap { library.item($0)?.remoteID }
        // Ses artık başka uygulamadan gelecek.
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        remoteStart = Task {
            do {
                try await engine.start(songs, at: song, from: start, repeating: remoteRepeat)
                guard !Task.isCancelled else { return }
                remoteStart = nil
                remoteReady = true
                remoteTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
                    MainActor.assumeIsolated { Player.shared.remoteTick() }
                }
            } catch {
                guard !Task.isCancelled else { return }
                remoteStart = nil
                isPlaying = false
                library.message = "\(service.title) çalamadı. \(error.localizedDescription)"
            }
        }
    }

    private func remoteTick() {
        guard let remote, remoteReady, let state = remote.state() else { return }
        let nearEnd = duration > 0 && time >= duration - 5
        var match = remoteRun.first { state.song != nil && library.item($0)?.remoteID == state.song }
            ?? state.song.flatMap { remoteAliases[$0] }
            ?? state.index.flatMap { remoteRun.indices.contains($0) ? remoteRun[$0] : nil }
        
        // Sıra bitince servis durur, başa döner ya da kendi önerisine geçer.
        if isPlaying, nearEnd, currentID == remoteRun.last, remoteRepeat == .off,
           state.playing ? match == nil : (state.stopped || state.time < 1) {
            if state.playing { remote.pause() }
            endRemote()
            isPlaying = false
            return itemEnded()
        }
        if state.playing, match == nil, let song = state.song {
            if remoteAliases.isEmpty, time < 10 {
                match = currentID
            } else if nearEnd, let place = remoteRun.firstIndex(where: { $0 == currentID }), place + 1 < remoteRun.count {
                match = remoteRun[place + 1]
            } else {
                // Kullanıcı o uygulamada başka bir şey açmış.
                endRemote()
                isPlaying = false
                return
            }
            remoteAliases[song] = match
        }
        if state.playing, let match, match != currentID, let item = library.item(match) {
            currentID = match
            duration = item.duration
            library.update(match) { $0.lastPlayed = Date() }
        }
        isPlaying = state.playing
        time = state.time
        if state.duration > 0 { duration = state.duration }
        if case .at(let date) = sleep, date <= Date() {
            sleep = .off
            pause()
        }
    }

    private func requeueRemote() {
        guard remote != nil, currentID != nil else { return }
        startRemote(from: time, autoplay: isPlaying)
    }

    private func endRemote() {
        remoteStart?.cancel()
        remoteStart = nil
        remoteReady = false
        remoteTimer?.invalidate()
        remoteTimer = nil
    }

    /// `unless`: aynı servis hemen yeniden başlayacaksa araya durdurma sokma.
    private func stopRemote(unless next: RemoteEngine? = nil) {
        guard let old = remote else { return }
        if remoteReady || remoteStart != nil, old !== next { old.pause() }
        endRemote()
        remote = nil
        isPlaying = false
    }

    private func interrupted(type: UInt?, options: UInt) {
        guard remote == nil else { return }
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
        // Bu servislerde kilit ekranını çalan uygulama yönetir.
        guard let item = current, remote == nil else {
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
