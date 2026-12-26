set -eo pipefail
xcodebuild -version; X=$(ls -d /Applications/Xcode_*.app | sort -V | grep -vi beta | tail -1); echo "$X"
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
say -v Samantha -o talk.aiff "Hello and welcome to the show. Today we are talking about music, records, and why people still love vinyl. My guest has collected albums for thirty years."; ffmpeg -v error -i talk.aiff "media/konusma.m4a"
ffmpeg -v error -f lavfi -i "testsrc2=s=320x180:d=5" -pix_fmt yuv420p -c:v h264_videotoolbox media/sessiz.mp4
mkdir -p z/CD1 z/CD2
ffmpeg -v error -f lavfi -i "sine=700:d=5" -metadata title="Zip Bir" z/CD1/01.mp3
ffmpeg -v error -f lavfi -i "sine=800:d=5" z/CD2/01.wav; echo x > z/notlar.txt
(cd z && zip -q9r ../test.zip CD1 notlar.txt && zip -q0r ../test.zip CD2)
}
prep > prep.log 2>&1 &
PREP=$!
python3 .github/patch.py
SIGN="CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual"
xcodebuild -project TMusic.xcodeproj -scheme TMusic -configuration Debug -destination "generic/platform=iOS Simulator" ARCHS=arm64 -derivedDataPath dd $SIGN build > build.log 2>&1 || { grep -E "error:" build.log | sort -u | head -9 | sed "s/^/::error::/"; tail -30 build.log; exit 1; }
grep "warning:" build.log | sort -u || true
if [ "$DEVICE" = iPhone ]; then xcodebuild -project TMusic.xcodeproj -scheme TMusic -configuration Release -destination "generic/platform=iOS" -archivePath a.xcarchive -derivedDataPath dd2 CODE_SIGNING_ALLOWED=NO archive > rel.log 2>&1 && echo "::notice::archive ok $(ls a.xcarchive/Products/Applications/TMusic.app/Frameworks 2>/dev/null | tr '\n' ' ')" || { grep error: rel.log | head -5 | sed "s/^/::error::/"; exit 1; }; fi
wait $PREP || { cat prep.log; exit 1; }
for d in $DEVICE; do
  id=$(xcrun simctl list devices available | grep "$d" | grep -oE '[0-9A-F-]{36}' | head -1)
  xcrun simctl boot $id; xcrun simctl bootstatus $id >/dev/null
  [ "$d" = iPad ] && xcrun simctl ui $id appearance dark
  xcrun simctl install $id dd/Build/Products/Debug-iphonesimulator/TMusic.app
  docs=$(xcrun simctl get_app_container $id com.talhagks.tmusic data)/Documents
  rm -f "$docs/log.txt"; cp media/* "$docs/"; mkdir -p "$docs/../tmp"; cp test.zip "$docs/../tmp/"
  xcrun simctl privacy $id grant media-library com.talhagks.tmusic || true
  xcrun simctl launch $id com.talhagks.tmusic
  seen=0
  for i in $(seq 900); do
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
