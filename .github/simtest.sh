set -eo pipefail
mkdir -p shots media
prep() {
which ffmpeg || brew install -q ffmpeg
n=0
while IFS='|' read t ar al c; do n=$((n+1))
  ffmpeg -nostdin -v error -f lavfi -i "gradients=s=600x600:c0=$c:c1=0x101020:x0=0:y0=0:x1=600:y1=600" -frames:v 1 -y c.png
  ffmpeg -nostdin -v error -f lavfi -i "sine=$((n*60+200)):d=40" -i c.png -map 0 -map 1 -c:v mjpeg -disposition:v attached_pic -id3v2_version 3 -metadata title="$t" -metadata artist="$ar" -metadata album="$al" "media/0$n.mp3"
done <<X
Gece Yolu|Şule Işık|Şehir Işıkları|0xe0523a
Uzak Kıyı|Şule Işık|Şehir Işıkları|0xe0523a
Yağmur Sonrası|Mavi Oda|Pencere|0x2f8fd0
İlk Tren|Mavi Oda|Pencere|0x2f8fd0
Portakal|Ege Trio|Bahçe|0xf0a020
X
ffmpeg -v error -f lavfi -i "sine=440:d=30" "media/Deniz - Çığlık.mp3"
ffmpeg -v error -f lavfi -i "testsrc2=s=1280x720:d=90" -f lavfi -i "sine=220:d=90" -pix_fmt yuv420p -c:v h264_videotoolbox -b:v 2M "media/Teknoloji Sohbeti - Bölüm 1.mp4"
}
prep > prep.log 2>&1 &
PREP=$!
python3 - <<'P'
q='TMusic/LibraryView.swift';t=open(q).read();t=t.replace('State private var section = Section.songs','State private var section = Section.albums')
if __import__('os').environ['DEVICE']=='iPad': open(q,'w').write(t)
p='TMusic/TMusicApp.swift';s=open(p).read()
s=s.replace("        .onOpenURL","""        .task {
            func log(_ t: String) {
                let u = URL.documentsDirectory.appending(path: "log.txt")
                let old = (try? String(contentsOf: u, encoding: .utf8)) ?? ""
                try? (old + t + "\\n").write(to: u, atomically: true, encoding: .utf8)
            }
            func nap(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
            await library.importFiles([], as: .music)
            await nap(3)
            for i in library.items { log("\\(i.title)|\\(i.artist)|\\(i.duration)|\\(i.isVideo)|\\(i.kind)|art=\\(library.art(i) != nil)") }
            let music = library.list(.music, search: "", sort: .title)
            guard let first = music.first, let pod = library.items.first(where: { $0.isVideo }) else { log("EKSIK"); return }
            player.play(first, from: music)
            await nap(8)
            log("music t=\\(player.time) playing=\\(player.isPlaying) next=\\(player.upNext.count)")
            player.seek(to: player.duration - 2); await nap(6)
            log("autoadvance=\\(player.currentID == music.last?.id && music.count > 1) t=\\(player.time)")
            player.showPlayer = true; await nap(3)
            let disc = library.albums().first { $0.items.count > 1 }!
            player.play(disc.items[0], from: disc.items, album: true); await nap(5)
            log("record=\\(player.recordProgress) gaps=\\(player.recordGaps)")
            player.next(); player.seek(to: 36); await nap(3); log("record=\\(player.recordProgress)"); player.pause(); await nap(3)
            player.showPlayer = false; await nap(1)
            player.setSpeed(1.5)
            player.play(pod, from: [pod]); player.seek(to: 40); await nap(4)
            log("pod t=\\(player.time) rate=\\(player.av.rate)")
            player.play(first, from: music); await nap(1)
            log("saved=\\(library.item(pod.id)!.position)")
            library.playlists = [Playlist(name: "Yol için", items: music.map(\\.id))]; library.update(first.id) { $0.favorite = true }
            let songs = library.items.filter { $0.album == "Pencere" || $0.title == "Çığlık" }
            library.saveAlbum(name: "Kış Albümü", artist: "", songs: Set(songs.map(\\.id)), replacing: [], cover: library.art(songs.first { $0.album == "Pencere" }!))
            await nap(1)
            log("albums=" + library.albums().map { "\\($0.title):\\($0.items.count):\\($0.subtitle)" }.joined(separator: ","))
            log("coverSet=\\(songs.allSatisfy { library.art($0) != nil })")
            let folder = URL.temporaryDirectory.appending(path: "Klasor"); try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? FileManager.default.copyItem(at: library.url(first), to: folder.appending(path: "yeni.mp3"))
            let got = await library.importFiles([folder], as: .music); log("folder=\\(got.count) msg=\\(library.message ?? "-")")
            tab = .music; await nap(3); Dialogs.shared.album = AlbumDraft(name: "Kış Albümü", artist: "", songs: songs.map(\\.id)); await nap(4); Dialogs.shared.album = nil; await nap(1); tab = .podcasts; await nap(4); tab = .playlists; await nap(4)
            player.play(library.item(pod.id)!, from: [pod]); player.showPlayer = true; await nap(3)
            log("resumed t=\\(player.time)"); await nap(5)
            player.seek(to: 88); await nap(4)
            log("finished=\\(library.item(pod.id)!.finished) playing=\\(player.isPlaying) msg=\\(library.message ?? "-")")
            log("DONE")
        }
        .onOpenURL""")
if __import__('os').environ['DEVICE']=='iPhone': s=s.replace('NavigationStack { PlaylistsView() }','NavigationStack { if let a = library.albums().first { GroupView(group: a) } }')
open(p,'w').write(s)
P
xcodebuild -project TMusic.xcodeproj -target TMusic -configuration Debug -sdk iphonesimulator ONLY_ACTIVE_ARCH=NO ARCHS=arm64 SYMROOT="$PWD/build" CODE_SIGNING_ALLOWED=NO build > build.log 2>&1 || { grep -E "error:" build.log | sort -u | head -9 | sed "s/^/::error::/"; tail -30 build.log; exit 1; }
grep "warning:" build.log | sort -u || true
wait $PREP || { cat prep.log; exit 1; }
for d in $DEVICE; do
  id=$(xcrun simctl list devices available | grep "$d" | grep -oE '[0-9A-F-]{36}' | head -1)
  xcrun simctl boot $id; xcrun simctl bootstatus $id >/dev/null
  [ "$d" = iPad ] && xcrun simctl ui $id appearance dark
  xcrun simctl install $id build/Debug-iphonesimulator/TMusic.app
  xcrun simctl launch $id com.talhagks.tmusic; sleep 6; xcrun simctl io $id screenshot shots/$d-00.png
  xcrun simctl terminate $id com.talhagks.tmusic
  docs=$(xcrun simctl get_app_container $id com.talhagks.tmusic data)/Documents
  rm -f "$docs/log.txt"; cp media/* "$docs/"
  xcrun simctl launch $id com.talhagks.tmusic
  for i in $(seq 10 62); do sleep 1.2; xcrun simctl io $id screenshot shots/$d-$i.png >/dev/null 2>&1; done
  for i in $(seq 30); do grep -q -E "DONE|EKSIK" "$docs/log.txt" && break; sleep 2; done
  echo "=== $d"; cat "$docs/log.txt"
  echo "::notice::$d $(tr '\n' ';' < "$docs/log.txt")"
  xcrun simctl shutdown $id
done
W=300; T=6x2; [ "$DEVICE" = iPad ] && W=520 && T=4x3
ffmpeg -v error -pattern_type glob -i "shots/*.png" -vf "scale=$W:-2,tile=$T" -q:v 6 sheet%d.jpg
for f in sheet*.jpg; do echo "@@BEGIN $f"; base64 -b 900 < $f | sed "s/^/@@/"; done
echo "@@END"
