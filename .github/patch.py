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
            var picks: [(Show, Episode)] = []
            for t in ["https://feeds.megaphone.fm/GLT1412515089", "https://feeds.twit.tv/twit_video_hd.xml", "https://feeds.transistor.fm/podcast-pulse", "https://podnews.net/rss", "https://feeds.transistor.fm/build-your-saas", "https://feeds.podcastindex.org/pc20.xml", "TED Talks Daily video", "The Diary Of A CEO", "Barış Özcan", "Mel Robbins", "Huberman Lab"] {
                do {
                    var show = Show(feed: t, title: "", author: "", art: "")
                    if !t.hasPrefix("http") { guard let f = try await PodcastService.search(t).first else { log("\(t): yok"); continue }; show = f }
                    let (s, e) = try await PodcastService.load(show)
                    let v = e.filter { $0.watchURL != nil }, extra = e.filter { $0.video != nil }
                    log("\(s.title): bolum=\(e.count) video=\(v.count) ek=\(extra.count) ilk=\(String((extra.first?.video ?? v.first?.watchURL ?? "-").prefix(110)))")
                    if let one = v.first { picks.append((s, one)) }
                } catch { log("\(t) ERR \(error.localizedDescription)") }
            }
            var seen = 0
            for (show, ep) in picks.sorted(by: { ($0.1.video != nil ? 0 : 1) < ($1.1.video != nil ? 0 : 1) }).prefix(3) {
                guard let item = library.watch(ep, of: show) else { log("watch nil"); continue }
                player.play(item, from: [item]); player.showPlayer = true
                var n = 0; while player.time < 2, library.message == nil, n < 40 { await nap(0.5); n += 1 }
                log("izle \(ep.title.prefix(40)): t=\(Int(player.time)) d=\(Int(player.duration)) boyut=\(player.av.currentItem?.presentationSize ?? .zero) on=\(player.isPlaying) msg=\(library.message ?? "-")")
                if seen < 1 { await shot("izle"); seen += 1 }
                player.seek(to: 60); await nap(4); log("sar t=\(Int(player.time))"); library.message = nil
            }
            await library.importFiles([], as: .music)
            let st = library.items.filter { $0.stream != nil }; log("taramadan sonra kalan=\(st.count) konum=\(st.map { Int($0.position) }) kapak=\(st.map { library.art($0) != nil })")
            if let one = st.first, let ep = picks.first(where: { $0.1.id + "#video" == one.episode }) { log("yeniden ayni=\(library.watch(ep.1, of: ep.0)?.id == one.id)") }
            player.showPlayer = false; await nap(1.5)
            let bad = library.watch(Episode(id: "bad", title: "Bozuk", url: "https://www.w3schools.com/html/yok.mp4", type: "video/mp4", date: nil, duration: 5, art: ""), of: Show(feed: "", title: "X", author: "", art: ""))!
            player.play(bad, from: [bad]); await nap(6); log("bozuk on=\(player.isPlaying) msg=\(library.message ?? "-")"); library.message = nil; await nap(1)
            library.items.filter { $0.stream != nil }.forEach { library.delete($0) }; log("silindi kalan=\(library.items.filter { $0.stream != nil }.count) msg=\(library.message ?? "-")")
            if let p = picks.first { Dialogs.shared.findPodcast = PodcastQuery(text: p.0.feed); await nap(8); await shot("liste"); await nap(8) }
            log("DONE")
        }
        .onOpenURL'''
put('TMusic/TMusicApp.swift',('        .onOpenURL',test),('import SwiftUI\n','import Speech\nimport SwiftUI\n'))
