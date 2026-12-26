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
            func made(_ r: ClosedRange<Int>, _ sv: StreamService) -> [StreamSong] { r.map { StreamSong(service: sv, id: "id\($0)", title: "\(sv.title) \($0)", artist: "S", album: sv.title, disc: 1, track: $0, duration: 9, art: "") } }
            await library.addStream(made(1...4, .spotify)); await library.addStream(made(1...3, .apple))
            await library.addStream(made(5...6, .spotify), playlist: "rock")
            library.playlists.append(Playlist(name: "karisik", items: [library.items.first { $0.remoteID == "id1" }!.id, library.items.first { $0.service == nil }!.id]))
            let sp = library.items.filter { $0.service == .spotify }
            player.play(sp[1], from: sp); await nap(3); log("caliyor \(player.current?.title ?? "-") \(player.isPlaying)")
            Dialogs.shared.removingSpotify = true; await shot("sor"); Dialogs.shared.removingSpotify = false; await nap(1)
            library.removeSpotify(); await nap(2)
            log("sonra spotify=\(library.items.filter { $0.service == .spotify }.count) apple=\(library.items.filter { $0.service == .apple }.count) dosya=\(library.items.filter { $0.service == nil }.count) listeler=\(library.playlists.map { "\($0.name):\($0.items.count)" }) calan=\(player.current?.title ?? "-") \(player.isPlaying) calls=\(FakeEngine.last?.calls ?? []) msg=\(library.message ?? "-")")
            let songs = (try? await AppleCatalog.songs("come together beatles")) ?? []; log("apple arama \(songs.count)")
            Dialogs.shared.stream = .apple; await shot("apple"); Dialogs.shared.stream = nil
            log("DONE")
        }
        .onOpenURL'''
put('TMusic/TMusicApp.swift',('        .onOpenURL',test),('import SwiftUI\n','import Speech\nimport SwiftUI\n'))
