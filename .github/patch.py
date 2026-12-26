import os
def put(p,*rs):
    s=open(p).read()
    for a,b in rs:
        assert s.count(a)==1,(p,a)
        s=s.replace(a,b)
    open(p,'w').write(s)
put('TMusic/StreamView.swift',('State private var text = ""','State private var text = UserDefaults.standard.string(forKey: "q") ?? ""'),('        focused = true\n','        await find()\n'))
put('TMusic/ConvertView.swift',('@State var link = ""','@State var link = UserDefaults.standard.string(forKey: "vlink") ?? ""'),('asSong = true','asSong = UserDefaults.standard.object(forKey: "vsong") as? Bool ?? true'),('        .onDisappear {','        .task { try? await Task.sleep(for: .seconds(1)); start() }\n        .onDisappear {'))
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
            for (link, song) in [("https://www.w3schools.com/html/mov_bbb.mp4", true), ("https://www.w3schools.com/html/mov_bbb.mp4", false), ("https://www.w3schools.com/html/horse.mp3", true), ("https://www.youtube.com/watch?v=abc", true), ("https://www.w3schools.com/html/", true), ("https://www.w3schools.com/html/yok.mp4", true)] {
                let before = Set(library.items.map(\.id))
                UserDefaults.standard.set(link, forKey: "vlink"); UserDefaults.standard.set(song, forKey: "vsong")
                Dialogs.shared.convert = true
                var n = 0; while library.message == nil, n < 80 { await nap(0.5); n += 1 }
                await nap(1); if n < 80, link.contains("mov_bbb") || link.contains("youtube") { await shot("sonuc") }
                log("\(link) sarki=\(song) -> \(library.items.filter { !before.contains($0.id) }.map { "\($0.file) \($0.kind.rawValue) video=\($0.isVideo) d=\(Int($0.duration))" }) msg=\(library.message ?? "-")")
                library.message = nil; await nap(1); Dialogs.shared.convert = false; await nap(1.5)
            }
            UserDefaults.standard.removeObject(forKey: "vlink"); Dialogs.shared.convert = true; await nap(1); await shot("bos"); Dialogs.shared.convert = false
            log("DONE")
        }
        .onOpenURL'''
put('TMusic/TMusicApp.swift',('        .onOpenURL',test),('import SwiftUI\n','import Speech\nimport SwiftUI\n'))
