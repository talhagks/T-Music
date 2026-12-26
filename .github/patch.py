import os
def put(p,*rs):
    s=open(p).read()
    for a,b in rs:
        assert s.count(a)==1,(p,a)
        s=s.replace(a,b)
    open(p,'w').write(s)
put('TMusic/StreamView.swift',('State private var text = ""','State private var text = UserDefaults.standard.string(forKey: "q") ?? ""'),('        focused = true\n','        await find()\n'))
put('TMusic/Player.swift',('.spotify: SpotifyEngine()','.spotify: FakeEngine()'))
open('TMusic/Fake.swift','w').write('''import Foundation
@MainActor final class FakeEngine: RemoteEngine {
    var songs: [String] = [], at = 0, base = 0.0, since = Date(), on = false, foreign = false, calls: [String] = []
    static weak var last: FakeEngine?
    let length = 9.0
    func start(_ songs: [String], at song: String, from seconds: Double, repeating: Player.Repeat) async throws {
        try await Task.sleep(for: .seconds(0.5))
        Self.last = self; self.songs = songs; at = songs.firstIndex(of: song)!; base = seconds; since = Date(); on = true; foreign = false
        calls.append("start\\(at)/\\(songs.count)")
    }
    func play() { since = Date(); on = true; calls.append("play") }
    func pause() { base = now; on = false; calls.append("pause") }
    func seek(to s: Double) { base = s; since = Date(); calls.append("seek") }
    func setRepeat(_ mode: Player.Repeat) { calls.append("rep") }
    var now: Double { on ? base + Date().timeIntervalSince(since) : base }
    func state() -> RemoteState? {
        while on, now >= length {
            base = 0; since = Date()
            if at + 1 < songs.count { at += 1 } else { foreign = true; break }
        }
        return RemoteState(playing: on, time: now, duration: length, song: foreign ? "baska" : songs[at])
    }
}
''')
test=r'''        .task {
            func log(_ t: String) {
                let u = URL.documentsDirectory.appending(path: "log.txt")
                let old = (try? String(contentsOf: u, encoding: .utf8)) ?? ""
                try? (old + t + "\n").write(to: u, atomically: true, encoding: .utf8)
            }
            func nap(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
            func shot(_ n: String) async { await nap(1.2); log("SHOT \(n)"); await nap(4) }
            await library.importFiles([], as: .music)
            await nap(3)
            log("start=\(library.items.count)")
            log("clean \(["Come Together (2019 Mix)", "Something - Remastered 2009", "Hey Ya!", "Stan (feat. Dido)", "(I Can't Get No) Satisfaction"].map(Lyrics.clean))")
            log("lrc \(Lyrics.parse("[ar:X]\n[00:01.50]bir\n[00:03.00][00:09.00]iki\n[00:05.00]").map { "\($0.start)-\($0.end) \($0.text)" })")
            for (t, a, d) in [("Come Together (2019 Mix)", "The Beatles", 259.0), ("Flashing Lights", "Kanye West, Dwele", 237.0), ("Gülpembe", "Barış Manço", 0.0), ("zzqx yok böyle", "kimse", 100.0)] {
                do { let c = try await Lyrics.find(title: t, artist: a, album: "", duration: d, file: nil); log("soz \(t): n=\(c.count) zamanli=\((c.first?.start ?? -1) >= 0)") } catch { log("soz \(t) ERR \(error.localizedDescription)") }
            }
            let video = library.items.first { $0.isVideo }!
            await library.extractAudio([library.url(video)], like: video)
            let made = library.items.first { !$0.isVideo && $0.title == video.title }
            log("ses \(made?.file ?? "YOK") \(made?.artist ?? "") d=\(made?.duration ?? 0) kind=\(made?.kind.rawValue ?? "") art=\(made.map { library.art($0) != nil } ?? false) msg=\(library.message ?? "-")")
            library.message = nil
            if let made { player.play(made, from: [made]); await nap(3); log("caliyor \(player.isPlaying) t=\(Int(player.time))") }
            await library.extractAudio([URL.documentsDirectory.appending(path: "sessiz.mp4")]); log("sessiz msg=\(library.message ?? "-")"); library.message = nil
            let songs = library.items.filter { $0.kind == .music && $0.service == nil }.prefix(3)
            let folder = URL.applicationSupportDirectory.appending(path: "Subtitles")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let list = Array(songs)
            let cues = (0..<20).map { Cue(start: Double($0) * 3, end: Double($0) * 3 + 3, text: "Deneme söz satırı \($0 + 1)") }
            try? JSONEncoder().encode(cues).write(to: folder.appending(path: "\(list[0].id.uuidString).json"))
            try? JSONEncoder().encode(cues.map { Cue(start: -1, end: -1, text: $0.text) }).write(to: folder.appending(path: "\(list[1].id.uuidString).json"))
            UserDefaults.standard.set(true, forKey: "lyrics")
            player.play(list[0], from: list, album: true); player.showPlayer = true; await nap(9); await shot("zamanli")
            player.next(); await nap(1); await shot("duz")
            player.next(); await nap(8); await shot("yok")
            log("yok: \(Subtitles.shared.lyricProblem)")
            UserDefaults.standard.set(false, forKey: "lyrics"); await shot("pikap")
            player.showPlayer = false; await nap(1)
            log("DONE")
        }
        .onOpenURL'''
put('TMusic/TMusicApp.swift',('        .onOpenURL',test),('import SwiftUI\n','import Speech\nimport SwiftUI\n'))
