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
            do {
                log("country=\(await AppleCatalog.country())")
                let songs = try await AppleCatalog.songs("the beatles come together")
                log("songs=\(songs.count) \(songs.first?.title ?? "-") \(songs.first?.album ?? "-")")
                let albums = try await AppleCatalog.albums("the beatles abbey road")
                let album = albums.first!
                let tracks = try await AppleCatalog.tracks(of: album)
                log("album=\(album.title) \(album.count) tracks=\(tracks.count) \(tracks.prefix(3).map(\.title))")
                for link in ["https://music.apple.com/tr/album/x/\(album.id)?i=\(tracks[1].id)", "https://music.apple.com/tr/album/x/\(album.id)", "https://music.apple.com/tr/playlist/x/pl.123", "https://youtube.com/x"] {
                    do { switch try await AppleCatalog.resolve(link) { case .song(let x): log("link song \(x.title)"); case .album(let x): log("link album \(x.title)") } } catch { log("link err \(error.localizedDescription)") }
                }
                UserDefaults.standard.set("daft punk", forKey: "q")
                Dialogs.shared.stream = .apple; await nap(5); await shot("apple"); Dialogs.shared.stream = nil; await nap(2)
                UserDefaults.standard.set("", forKey: "q")
                Dialogs.shared.stream = .spotify; await nap(2); await shot("spotify"); Dialogs.shared.stream = nil; await nap(2)
                await library.addStream(tracks); await library.addStream(tracks)
                await library.scan()
                let group = library.albums().first { $0.title == album.title }
                log("added=\(group?.items.count ?? 0) \(group?.items.prefix(3).map(\.title) ?? []) art=\(group?.items.first.map { library.art($0) != nil } ?? false)")
                player.playAll(group!.items, shuffled: false, album: true)
                await nap(24); log("apple playing=\(player.isPlaying) msg=\(library.message ?? "-")")
                library.message = nil; player.showPlayer = false; await nap(1)
            } catch { log("ERR \(error)") }
            let ids = ["3EYOJ48Et32uATr9ZmLnAo", "6dGnYIeXmHdcikdzNNDMm2", "2EqlS6tkEnglzr7tkKAAYD"]
            log("parse \(SpotifyCatalog.parse("https://open.spotify.com/intl-tr/album/\(ids[0])?si=a").map { $0.kind + $0.id } ?? "nil") \(SpotifyCatalog.parse("spotify:track:\(ids[1])").map { $0.kind + $0.id } ?? "nil") \(SpotifyCatalog.parse("https://open.spotify.com/artist/\(ids[0])") == nil)")
            var made: [StreamSong] = []
            for (i, id) in ids.enumerated() {
                let song = SpotifyCatalog.song(["type": "track", "id": id, "name": "Parça \(i + 1)", "artists": [["name": "Deneme"]], "album": ["name": "Spotify Albümü", "images": [["url": "https://is1-ssl.mzstatic.com/x.jpg"]]], "duration_ms": 9000, "disc_number": 1, "track_number": i + 1])!
                made.append(song)
            }
            await library.addStream(made)
            let own = library.items.first { $0.service == nil && $0.kind == .music }!
            let list = made.compactMap { m in library.items.first { $0.remoteID == m.id } } + [own]
            player.play(list[0], from: list, album: true); player.showPlayer = true
            @MainActor func now(_ t: String) { log("\(t): \(player.current?.title ?? "-") t=\(Int(player.time)) d=\(Int(player.duration)) on=\(player.isPlaying) msg=\(library.message ?? "-")") }
            await nap(4); now("s1")
            await shot("turntable"); await nap(2); now("s2")
            player.pause(); await nap(2); now("pause"); player.resume(); await nap(1); now("resume")
            player.seek(to: 7); await nap(5); now("s3 bekle")
            player.next(); await nap(2); now("son"); await nap(10); now("dosyaya gecti")
            log("calls \(FakeEngine.last?.calls ?? [])")
            player.play(list[2], from: Array(list[0...2])); await nap(12); now("sira bitti")
            player.resume(); await nap(2); now("yeniden")
            player.play(own, from: [own]); await nap(3); now("dosya")
            player.showPlayer = false; await nap(1)
            let vtt = "WEBVTT\r\n\r\n1\r\n00:00:01.000 --> 00:00:02.500\r\n<v Ali>Merhaba\r\n\r\n00:02.600 --> 00:04.000\r\ndünya &amp; herkes\r\n"
            log("vtt \(Subtitles.parse(Data(vtt.utf8)).map { "\($0.start)-\($0.end) \($0.text)" })")
            let video = library.items.first { $0.isVideo }!
            let folder = URL.applicationSupportDirectory.appending(path: "Subtitles")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let cues = (0..<30).map { Cue(start: Double($0) * 3, end: Double($0) * 3 + 3, text: "Bu \($0 + 1). altyazı satırı, biraz da uzun olsun diye devam ediyor.") }
            try? JSONEncoder().encode(cues).write(to: folder.appending(path: "\(video.id.uuidString).json"))
            UserDefaults.standard.set(true, forKey: "subtitles")
            player.play(video, from: [video]); player.showPlayer = true; await nap(8); await shot("video")
            library.message = nil
            if let talk = library.items.first(where: { $0.file == "konusma.m4a" }) {
                library.update(talk.id) { $0.kind = .podcast; $0.title = "Konuşma" }
                player.play(library.item(talk.id)!, from: [talk]); await shot("bos")
                Subtitles.shared.create(talk.id, language: "en-US")
                for _ in 0..<90 { await nap(1); if Subtitles.shared.progress[talk.id] == nil { break } }
                log("konusma \(Subtitles.shared.cues(talk.id).prefix(4).map { "\($0.start) \($0.text)" }) msg=\(library.message ?? "-")")
                library.message = nil
                try? JSONEncoder().encode(cues).write(to: folder.appending(path: "\(talk.id.uuidString).json"))
                if #available(iOS 26, *) { log("tr transcriber=\(await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "tr-TR"))?.identifier ?? "yok") dict=\(await DictationTranscriber.supportedLocale(equivalentTo: Locale(identifier: "tr-TR"))?.identifier ?? "yok")") }
            }
            player.showPlayer = false; await nap(1)
            log("DONE")
        }
        .onOpenURL'''
put('TMusic/TMusicApp.swift',('        .onOpenURL',test),('import SwiftUI\n','import Speech\nimport SwiftUI\n'))
