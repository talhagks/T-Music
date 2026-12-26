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
mkdir -p z/CD1 z/CD2
ffmpeg -v error -f lavfi -i "sine=700:d=5" -metadata title="Zip Bir" z/CD1/01.mp3
ffmpeg -v error -f lavfi -i "sine=800:d=5" z/CD2/01.wav; echo x > z/notlar.txt
(cd z && zip -q9r ../test.zip CD1 notlar.txt && zip -q0r ../test.zip CD2)
}
prep > prep.log 2>&1 &
PREP=$!
python3 - <<'P'
q='TMusic/LibraryView.swift';t=open(q).read();t=t.replace('State private var section = Section.songs','State private var section = Section.albums')
if __import__('os').environ['DEVICE']=='iPad': open(q,'w').write(t)
w='TMusic/AppleMusicView.swift';t=open(w).read()
assert 'State private var text = ""' in t and 'focused = true\n' in t
t=t.replace('State private var text = ""','State private var text = UserDefaults.standard.string(forKey: "q") ?? ""').replace('focused = true\n','await find()\n')
open(w,'w').write(t)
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
            func shot(_ n: String) async { await nap(1.2); log("SHOT \\(n)"); await nap(4) }
            log("start=\\(library.items.count)")
            do {
                log("country=\\(await AppleCatalog.country())")
                let songs = try await AppleCatalog.songs("the beatles come together")
                log("songs=\\(songs.count) \\(songs.first.map { "\\($0.title)|\\($0.artist)|\\($0.album)|\\($0.duration)" } ?? "-")")
                let albums = try await AppleCatalog.albums("the beatles abbey road")
                log("albums=\\(albums.prefix(4).map { "\\($0.title) \\($0.count)" })")
                let album = albums.first!
                let tracks = try await AppleCatalog.tracks(of: album)
                log("tracks=\\(tracks.count) \\(tracks.prefix(3).map(\\.title))")
                for link in ["https://music.apple.com/tr/album/x/\\(album.id)?i=\\(tracks[1].id)", "https://music.apple.com/tr/album/x/\\(album.id)", "https://music.apple.com/tr/playlist/x/pl.123", "https://youtube.com/x"] {
                    do { switch try await AppleCatalog.resolve(link) { case .song(let x): log("link song \\(x.title)"); case .album(let x): log("link album \\(x.title)") } } catch { log("link err \\(error.localizedDescription)") }
                }
                UserDefaults.standard.set("daft punk", forKey: "q")
                Dialogs.shared.appleMusic = true; await nap(5); await shot("search"); Dialogs.shared.appleMusic = false; await nap(2)
                await library.addApple(tracks)
                await library.addApple(tracks)
                UserDefaults.standard.set("https://music.apple.com/tr/album/x/\\(album.id)", forKey: "q")
                Dialogs.shared.appleMusic = true; await nap(6); await shot("album"); Dialogs.shared.appleMusic = false; await nap(2)
                await library.scan()
                let group = library.albums().first { $0.title == album.title }
                log("added=\\(group?.items.count ?? 0) \\(group?.items.prefix(3).map(\\.title) ?? []) art=\\(group?.items.first.map { library.art($0) != nil } ?? false)")
                player.playAll(group!.items, shuffled: false, album: true)
                await nap(5); log("apple1 playing=\\(player.isPlaying) t=\\(player.time) msg=\\(library.message ?? "-")")
                await shot("turntable")
                player.next(); await nap(2); player.toggle(); await nap(1); player.toggle(); await nap(1); player.seek(to: 20); player.setShuffle(true); player.setShuffle(false); player.cycleRepeat(); player.cycleRepeat(); player.cycleRepeat()
                await nap(3); log("apple2 \\(player.current?.title ?? "-") msg=\\(library.message ?? "-")")
                library.message = nil
                let own = library.items.first { $0.apple == nil && $0.kind == .music }!
                player.play(own, from: [own]); await nap(4)
                log("file playing=\\(player.isPlaying) t=\\(player.time) \\(player.current?.title ?? "-") msg=\\(library.message ?? "-")")
                player.showPlayer = false; await nap(2)
            } catch { log("ERR \\(error)") }
            tab = .music; await nap(2); await shot("music")
            log("DONE")
        }
        .onOpenURL""")
if __import__('os').environ['DEVICE']=='iPhone': s=s.replace('NavigationStack { PlaylistsView() }','NavigationStack { if let a = library.albums().first { GroupView(group: a) } }')
open(p,'w').write(s)
P
SIGN="CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual"
xcodebuild -project TMusic.xcodeproj -target TMusic -configuration Debug -sdk iphonesimulator ONLY_ACTIVE_ARCH=NO ARCHS=arm64 SYMROOT="$PWD/build" $SIGN build > build.log 2>&1 || { grep -E "error:" build.log | sort -u | head -9 | sed "s/^/::error::/"; tail -30 build.log; exit 1; }
grep "warning:" build.log | sort -u || true
wait $PREP || { cat prep.log; exit 1; }
for d in $DEVICE; do
  id=$(xcrun simctl list devices available | grep "$d" | grep -oE '[0-9A-F-]{36}' | head -1)
  xcrun simctl boot $id; xcrun simctl bootstatus $id >/dev/null
  [ "$d" = iPad ] && xcrun simctl ui $id appearance dark
  xcrun simctl install $id build/Debug-iphonesimulator/TMusic.app
  docs=$(xcrun simctl get_app_container $id com.talhagks.tmusic data)/Documents
  rm -f "$docs/log.txt"; cp media/* "$docs/"; mkdir -p "$docs/../tmp"; cp test.zip "$docs/../tmp/"
  xcrun simctl privacy $id grant media-library com.talhagks.tmusic || true
  xcrun simctl launch $id com.talhagks.tmusic
  seen=0
  for i in $(seq 700); do
    n=$(grep -ac "^SHOT" "$docs/log.txt" 2>/dev/null || true)
    if [ "${n:-0}" -gt $seen ]; then seen=$((seen+1)); xcrun simctl io $id screenshot shots/$d-1$seen.png >/dev/null 2>&1; fi
    grep -q "^DONE" "$docs/log.txt" 2>/dev/null && break; sleep 0.3
  done
  for f in err fin; do [ -f "$docs/$f.txt" ] && echo "$f: $(tr '\n' ' ' < "$docs/$f.txt" | cut -c1-900)" >> "$docs/log.txt"; done
  echo "=== $d"; cat "$docs/log.txt"
  echo "::notice::$d $(tr '\n' ';' < "$docs/log.txt")"
  xcrun simctl shutdown $id
done
W=300; T=6x2; [ "$DEVICE" = iPad ] && W=520 && T=4x3
ffmpeg -v error -pattern_type glob -i "shots/*.png" -vf "scale=$W:-2,tile=$T" -q:v 6 sheet%d.jpg
for f in sheet*.jpg; do echo "@@BEGIN $f"; base64 -b 900 < $f | sed "s/^/@@/"; done
echo "@@END"
