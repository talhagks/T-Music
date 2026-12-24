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
w='TMusic/EpisodeDownloads.swift';t=open(w).read()
def note(anchor,code):
    global t
    assert t.count(anchor)==1,anchor
    t=t.replace(anchor,anchor+code)
F='.write(to: URL.documentsDirectory.appending(path: "%s"), atomically: true, encoding: .utf8)\n'
note('        let inBackground = session.configuration.identifier != nil\n','        try? "bg=\\(inBackground) \\(error as NSError)"'+F%'err.txt')
note('        guard let job = Self.job(downloadTask.taskDescription) else { return }\n','        try? "finished bg=\\(session.configuration.identifier != nil) \\((downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0)"'+F%'fin.txt')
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
                let found = try await PodcastService.search("Joe Rogan")
                log("search=\\(found.count) \\(found.first?.title ?? "-")")
                let plain = try await PodcastService.resolve("https://podcasts.apple.com/tr/podcast/the-joe-rogan-experience/id360084272")
                let full = try await PodcastService.load(plain.show)
                log("jre=\\(full.show.title) n=\\(full.episodes.count) first=\\(full.episodes.first?.title ?? "-") date=\\(full.episodes.first?.date != nil) dur=\\(full.episodes.first?.duration ?? 0)")
                let (raw, _) = try await URLSession.shared.data(from: URL(string: "https://itunes.apple.com/lookup?id=360084272&entity=podcastEpisode&limit=5&country=tr")!)
                let rows = (try JSONSerialization.jsonObject(with: raw) as! [String: Any])["results"] as! [[String: Any]]
                let track = (rows.last!["trackId"] as! NSNumber).stringValue
                let link = "https://podcasts.apple.com/tr/podcast/x/id360084272?i=" + track
                let one = try await PodcastService.resolve(link)
                log("episode=\\(full.episodes.first { $0.id == one.episode }?.title ?? "YOK") want=\\(rows.last!["trackName"] ?? "")")
                library.shows = [full.show]
                Dialogs.shared.findPodcast = PodcastQuery(text: link); await nap(6); await shot("show"); Dialogs.shared.findPodcast = nil; await nap(1)
                let news = try await PodcastService.search("NPR News Now").first!
                let short = try await PodcastService.load(news).episodes.first!
                EpisodeDownloads.shared.start(short, of: news)
                for _ in 0..<60 { await nap(1); if library.items.contains(where: { $0.episode == short.id }) { break } }
                await nap(3)
                let got = library.items.first { $0.episode == short.id }
                log("download=\\(got?.title ?? "YOK")|\\(got?.artist ?? "")|\\(got?.duration ?? 0)|art=\\(got.map { library.art($0) != nil } ?? false) left=\\(EpisodeDownloads.shared.progress.count) msg=\\(library.message ?? "-")")
            } catch { log("ERR \\(error)") }
            tab = .podcasts; await nap(2); await shot("podcasts")
            log("DONE")
        }
        .onOpenURL""")
if __import__('os').environ['DEVICE']=='iPhone': s=s.replace('NavigationStack { PlaylistsView() }','NavigationStack { if let a = library.albums().first { GroupView(group: a) } }')
open(p,'w').write(s)
P
SIGN="CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual"; [ "$DEVICE" = iPad ] && SIGN="CODE_SIGNING_ALLOWED=NO"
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
  xcrun simctl launch $id com.talhagks.tmusic
  seen=0
  for i in $(seq 400); do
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
