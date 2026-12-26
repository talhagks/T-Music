# T-Music

iPhone ve iPad için müzik ve video podcast çalar. iOS / iPadOS 17 veya üstü gerekir.
Dosyaların yalnızca cihazında durur.

## Codemagic ve Diawi ile kurulum

Diawi yalnızca **ad hoc** imzalı uygulamaları kurabilir. Bunun için ücretli Apple Developer
hesabı gerekir ve her cihazın UDID'si hesaba kayıtlı olmalıdır.

1. [developer.apple.com](https://developer.apple.com/account/resources) üzerinde:
   - **Devices**: iPhone ve iPad'inin UDID'lerini ekle.
   - **Identifiers**: `com.talhagks.tmusic` adıyla bir App ID oluştur.
2. Codemagic'te GitHub deposunu ekle ve **codemagic.yaml** kullanmayı seç.
3. Codemagic > Team settings > **codemagic.yaml settings > Code signing identities**:
   - **iOS certificates**: bir *Apple Distribution* sertifikası oluştur veya yükle.
   - **iOS provisioning profiles**: bu App ID, sertifika ve iki cihaz için hazırlanmış
     *Ad Hoc* profilini yükle.
4. **T-Music (iPhone ve iPad, Diawi)** iş akışını çalıştır ve çıkan `.ipa` dosyasını indir.
5. Dosyayı [diawi.com](https://www.diawi.com) adresine yükle, bağlantıyı cihazda Safari ile aç.
6. Kurulumdan sonra uygulama açılmazsa Ayarlar > Gizlilik ve Güvenlik > **Geliştirici Modu**'nu aç.

App ID başkası tarafından alınmışsa yeni adı hem `codemagic.yaml` içinde hem de
`TMusic.xcodeproj/project.pbxproj` içinde değiştir. Yeni bir cihaz eklersen profili yenileyip
yeniden derlemen gerekir.

## Dosya ekleme

- **+** düğmesiyle Dosyalar'dan şarkı, video, klasör ya da zip seç, veya
- Dosyalar uygulamasında **iPhone'umda / iPad'imde > T-Music** klasörüne kopyala.
- **+ > Albüm ekle**: ad, sanatçı, kapak ve şarkıları seçerek albüm oluştur.
- **+ > Bağlantıdan albüm ekle**: archive.org albüm sayfası ya da doğrudan zip / MP3 bağlantısı.
  Spotify ve YouTube gibi siteler dosya vermediği için desteklenmez.
- **+ > Apple Music'ten ekle**: şarkı ya da albüm. Apple Music aboneliği ve T-Music'e Medya ve Apple Music izni gerekir;
  internetten çalar, dosya inmez. Uyku zamanlayıcısı bu şarkılarda çalışmaz.
- Eski sürümde Spotify'dan eklenenler **+ > Spotify şarkılarını sil** ile topluca kaldırılır.
- **+ > iTunes'tan aldıklarımı ekle**: iTunes Store'dan satın alınıp cihaza indirilen şarkılar.
  Apple Music aboneliğiyle inen şarkılar buradan eklenemez.
- **+ > Podcast ara veya bağlantı yapıştır**: Apple Podcasts bağlantısı, RSS adresi ya da podcast adı.
  Bölümler arka planda iner. Ücretli abonelik bölümleri desteklenmez.
  Altyazı yayından gelir; yoksa iOS 26 ve üstünde cihazda hazırlanır. Oynatıcıdaki konuşma balonuyla açılır.
- **+ > Videoyu şarkıya dönüştür**: Dosyalar'daki bir videonun sesini M4A şarkı olarak ekler.

Videosu yayınında olan bölümlerde (video podcast ya da `podcast:alternateEnclosure`) **ekran** düğmesi videoyu indirmeden açar.
Diğer bölümlerdeki **oynat** çerçevesi bölümü YouTube'un kendi sayfasında, uygulamadan çıkmadan arar; dosya inmez.

Şarkı sözleri oynatıcıdaki tırnaklı balonla açılır. Dosyanın içinde söz yoksa şarkının ve sanatçının adıyla
[LRCLIB](https://lrclib.net) arşivinde aranır.

Videolar Podcast bölümüne girer. MP3, M4A, WAV, FLAC, MP4 ve MOV çalar; MKV, AVI ve WebM çalmaz.
Uygulamayı silersen içindeki dosyalar da silinir; yeni sürümü eskisinin üstüne kur.
