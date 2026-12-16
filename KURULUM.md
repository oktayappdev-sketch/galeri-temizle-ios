# Galeri Temizle – iPhone kurulumu

iPhone'a App Store dışından uygulama kurmak için Apple, uygulamanın bir Apple hesabıyla imzalanmasını ister. Bunun için 3 yol var:

## Yol 1: Mac varsa (en kolay)
1. Mac'e App Store'dan **Xcode**'u kur (ücretsiz).
2. Terminal'de: `brew install xcodegen` (Homebrew yoksa önce https://brew.sh).
3. Bu klasörün içinde: `xcodegen generate` → `GaleriTemizle.xcodeproj` oluşur, çift tıkla aç.
4. Xcode'da sol üstte GaleriTemizle > **Signing & Capabilities** > Team: kendi Apple ID'ni seç (Xcode > Settings > Accounts'tan eklenir). Hata verirse Bundle Identifier'ı `com.SENINADIN.galeritemizle` gibi değiştir.
5. iPhone'u kabloyla bağla. iPhone'da **Ayarlar > Gizlilik ve Güvenlik > Geliştirici Modu**'nu aç (telefon yeniden başlar).
6. Xcode'da üstten iPhone'unu seç, ▶ (Run) bas.
7. İlk açılışta iPhone "güvenilmeyen geliştirici" derse: **Ayarlar > Genel > VPN ve Cihaz Yönetimi** > Apple ID'ne dokun > Güven.

## Yol 2: Mac yoksa (Windows)
1. Kodu ücretsiz bir GitHub deposuna yükle. İçindeki `.github/workflows/ios.yml` Apple bilgisayarında bulutta derler ve **GaleriTemizle.ipa** dosyası üretir (Actions sekmesi > son çalışma > Artifacts).
2. Windows'a **Sideloadly** kur (https://sideloadly.io), iTunes ve iCloud'un Apple sitesinden indirilen sürümlerini kur.
3. iPhone'u kabloyla bağla, .ipa'yı Sideloadly'ye sürükle, Apple ID'ni yaz, Start.
4. iPhone'da Geliştirici Modu'nu aç ve Yol 1'in 7. adımındaki gibi geliştiriciye güven.

## Bilmen gerekenler
- Ücretsiz Apple ID ile kurulan uygulama **7 gün** çalışır; sonra aynı adımla yeniden kurman gerekir (verilerin, yani çöp kutusu ve tutulanlar, kaybolmaz). Yılda 99 $ ödenen Apple Developer hesabıyla süre 1 yıl olur.
- Uygulama internete hiç bağlanmaz. Bu yüzden yalnızca iCloud'da duran (telefona indirilmemiş) fotoğraflar gösterilemez; kartta bunu yazar.
- "Hepsini sil" iPhone'un kendi onay penceresini açar. Silinenler Fotoğraflar > **Son Silinenler**'de 30 gün durur.
- Galeri izni sorulunca **Tam Erişime İzin Ver** seç.

## Yol 3: Mac yok, ücretli Apple Developer hesabı var (App Store / TestFlight)
Her şey GitHub'ın bulut Mac'inde yapılır, Mac gerekmez.
1. **App Store Connect > Kullanıcılar ve Erişim > Entegrasyonlar > App Store Connect API**: "Admin" rolüyle bir anahtar oluştur. Issuer ID'yi, Key ID'yi not al, .p8 dosyasını indir (yalnızca bir kez indirilebilir).
2. **developer.apple.com > Membership**: Team ID'ni not al.
3. GitHub deposunda **Settings > Secrets and variables > Actions**'a 4 sır ekle: `ASC_KEY_ID`, `ASC_ISSUER_ID`, `TEAM_ID`, `ASC_KEY_P8` (.p8 dosyasını metin olarak aç, tamamını yapıştır). Bu bilgileri sohbete yazma.
4. **App Store Connect > Uygulamalar > + Yeni Uygulama**: Paket kimliği `com.oktayappdevv.galeritemizle` (listede yoksa önce developer.apple.com > Identifiers'dan ekle; alınmışsa başka bir kimlik seç ve project.yml'de değiştir).
5. GitHub > **Actions > iPhone > Run workflow**. Derlenip imzalanır ve TestFlight'a yüklenir.
6. iPhone'a **TestFlight** uygulamasını kur; App Store Connect > TestFlight'tan kendini dahili test kullanıcısı olarak ekle. Uygulama 90 gün çalışır, yeni sürüm yükleyince süre yenilenir.
7. App Store'da herkese yayınlamak istersen: ekran görüntüleri, açıklama ve gizlilik politikası adresi ekleyip incelemeye gönder.
