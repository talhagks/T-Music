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
            Spotify.shared.clientID = "0123456789abcdef0123456789abcdef"
            log("sdk \(SPTAppRemote.appRemoteVersion()) donus=\(Spotify.isReturn(URL(string: "tmusic://spotify?x=1")!)) dosya=\(Spotify.isReturn(URL(fileURLWithPath: "/a.mp3")))")
            log("wake yuklu degil -> \(await Spotify.shared.wake(playing: "6dGnYIeXmHdcikdzNNDMm2"))")
            await library.addStream([StreamSong(service: .spotify, id: "id1", title: "Parça 1", artist: "X", album: "Y", disc: 1, track: 1, duration: 9, art: "")])
            player.play(library.items.first { $0.remoteID == "id1" }!, from: library.items.filter { $0.service != nil }); await nap(3)
            log("fake \(player.isPlaying) t=\(Int(player.time))"); player.pause()
            Dialogs.shared.stream = .spotify; await shot("kurulum"); Dialogs.shared.stream = nil
            func made(_ r: ClosedRange<Int>, _ al: String) -> [StreamSong] { r.map { StreamSong(service: .spotify, id: "\(al)\($0)", title: "\(al) \($0)", artist: al, album: al, disc: 1, track: $0, duration: 9, art: "") } }
            await library.addStream(made(1...4, "Tam")); await library.addStream(made(1...2, "Liste"))
            library.playlists.append(Playlist(name: "rock", items: library.items.filter { $0.album == "Liste" || $0.title == "Tam 1" }.map(\.id)))
            library.hideOldListSongs(); await nap(1)
            log("eski liste: albumler=\(library.albums().map { "\($0.title):\($0.items.count)" }) sanatci=\(library.artists().map(\.title)) rock=\(library.playlists.last!.items.compactMap { library.item($0) }.count)")
            log("DONE")
        }
        .onOpenURL'''
put('TMusic/TMusicApp.swift',('        .onOpenURL',test),('import SwiftUI\n','import Speech\nimport SpotifyiOS\nimport SwiftUI\n'))
