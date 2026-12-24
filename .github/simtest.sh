set -eo pipefail
mkdir -p shots media
gem list xcodeproj; gem list -i xcodeproj >/dev/null || sudo gem install xcodeproj -N
ruby -e 'require "xcodeproj"; p=Xcodeproj::Project.open("TMusic.xcodeproj"); p.targets.each{|t| t.build_configurations.each{|c| c.build_settings["CODE_SIGN_STYLE"]="Manual"}}; p.save; puts "::notice::GEM OK"'
xcodebuild -project TMusic.xcodeproj -scheme TMusic -configuration Release -destination generic/platform=iOS -archivePath build/a.xcarchive CODE_SIGNING_ALLOWED=NO archive > ar.log 2>&1 || { grep -E "error:" ar.log | sort -u | head -9 | sed "s/^/::error::/"; tail -20 ar.log; exit 1; }
echo "::notice::ARCHIVE $(ls build/a.xcarchive/Products/Applications)"; plutil -p build/a.xcarchive/Products/Applications/TMusic.app/Info.plist
git checkout TMusic.xcodeproj
which ffmpeg || brew install -q ffmpeg
ffmpeg -v error -f lavfi -i "sine=330:d=40" -metadata title="Gece Yolu" -metadata artist="Şule Işık" media/a.mp3
ffmpeg -v error -f lavfi -i "sine=440:d=30" "media/Deniz - Çığlık.mp3"
ffmpeg -v error -f lavfi -i "testsrc2=s=1280x720:d=90" -f lavfi -i "sine=220:d=90" -pix_fmt yuv420p -c:v h264_videotoolbox -b:v 2M "media/Teknoloji Sohbeti - Bölüm 1.mp4"
python3 - <<'P'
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
            player.showPlayer = true; await nap(8)
            player.showPlayer = false; await nap(1)
            player.setSpeed(1.5)
            player.play(pod, from: [pod]); player.seek(to: 40); await nap(4)
            log("pod t=\\(player.time) rate=\\(player.av.rate)")
            player.play(first, from: music); await nap(1)
            log("saved=\\(library.item(pod.id)!.position)")
            tab = 1; await nap(8)
            player.play(library.item(pod.id)!, from: [pod]); player.showPlayer = true; await nap(3)
            log("resumed t=\\(player.time)"); await nap(5)
            player.seek(to: 88); await nap(4)
            log("finished=\\(library.item(pod.id)!.finished) playing=\\(player.isPlaying) msg=\\(library.message ?? "-")")
            log("DONE")
        }
        .onOpenURL""");open(p,'w').write(s)
P
xcodebuild -project TMusic.xcodeproj -target TMusic -configuration Debug -sdk iphonesimulator ONLY_ACTIVE_ARCH=NO ARCHS=arm64 SYMROOT="$PWD/build" CODE_SIGNING_ALLOWED=NO build > build.log 2>&1 || { grep -E "error:" build.log | sort -u | head -9 | sed "s/^/::error::/"; tail -30 build.log; exit 1; }
grep "warning:" build.log | sort -u || true
for d in iPhone iPad; do
  id=$(xcrun simctl list devices available | grep "$d" | grep -oE '[0-9A-F-]{36}' | head -1)
  xcrun simctl boot $id; xcrun simctl bootstatus $id >/dev/null
  xcrun simctl install $id build/Debug-iphonesimulator/TMusic.app
  xcrun simctl launch $id com.talhagks.tmusic; sleep 6; xcrun simctl io $id screenshot shots/$d-00.png
  xcrun simctl terminate $id com.talhagks.tmusic
  docs=$(xcrun simctl get_app_container $id com.talhagks.tmusic data)/Documents
  rm -f "$docs/log.txt"; cp media/* "$docs/"
  xcrun simctl launch $id com.talhagks.tmusic
  for i in $(seq 10 32); do sleep 1.5; xcrun simctl io $id screenshot shots/$d-$i.png >/dev/null 2>&1; done
  for i in $(seq 30); do grep -q -E "DONE|EKSIK" "$docs/log.txt" && break; sleep 2; done
  echo "=== $d"; cat "$docs/log.txt"
  echo "::notice::$d $(tr '\n' ';' < "$docs/log.txt")"
  xcrun simctl shutdown $id
done
