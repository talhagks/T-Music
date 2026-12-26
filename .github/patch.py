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
            func made(_ r: ClosedRange<Int>) -> [StreamSong] { r.map { StreamSong(service: .spotify, id: "id\($0)", title: "Parça \($0)", artist: "Spotify Sanatçı", album: "Spotify Albüm", disc: 1, track: $0, duration: 9, art: "") } }
            @MainActor func state(_ t: String) { log("\(t): toplam=\(library.items.filter { $0.service != nil }.count) muzik=\(library.list(.music, search: "", sort: .title).filter { $0.service != nil }.count) album=\(library.albums().first { $0.title == "Spotify Albüm" }?.items.count ?? 0) sanatci=\(library.artists().contains { $0.title == "Spotify Sanatçı" }) listeler=\(library.playlists.map { "\($0.name):\($0.items.count)" })") }
            await library.addStream(made(1...5), playlist: "Yaz"); await nap(0.5); state("liste eklendi")
            await library.addStream(made(1...5), playlist: "Yaz"); await nap(0.5); state("yeniden")
            await library.addStream(made(2...2)); await nap(0.5); state("2 ayrica eklendi")
            tab = .playlists; await shot("listeler"); tab = .music; await shot("muzik"); tab = .home; await shot("ana")
            let list = library.playlists.first { $0.name == "Yaz" }!
            library.setListOnly(false, for: list); await nap(0.5); state("goster")
            library.setListOnly(true, for: list); await nap(0.5); state("gizle")
            let own = library.items.first { $0.service == nil && $0.kind == .music }!
            library.playlists.append(Playlist(name: "Kendi", items: [own.id])); library.setListOnly(true, for: library.playlists.last!); await nap(0.5)
            log("kendi gizli=\(!library.list(.music, search: "", sort: .title).contains { $0.id == own.id })")
            library.update(library.items.first { $0.remoteID == "id4" }!.id) { $0.favorite = true }
            player.play(library.items.first { $0.remoteID == "id1" }!, from: library.items.filter { $0.service != nil }); await nap(2)
            library.playlists[0].items.removeAll { $0 == library.items.first { $0.remoteID == "id5" }!.id }; await nap(0.5); state("5 listeden cikti")
            library.playlists.removeAll(); await nap(1); state("listeler silindi")
            log("kendi gorunur=\(library.list(.music, search: "", sort: .title).contains { $0.id == own.id }) calan=\(player.current?.title ?? "-")")
            await library.addStream(made(1...3)); await nap(0.5); state("album eklendi")
            log("DONE")
        }
        .onOpenURL'''
put('TMusic/TMusicApp.swift',('        .onOpenURL',test),('import SwiftUI\n','import Speech\nimport SwiftUI\n'))
