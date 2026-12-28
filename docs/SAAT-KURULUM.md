# Saate kurulum

Saat uygulamasını kendi saatinize kurmak için adım adım rehber. Saatinize göre bölümü seçin:

| Saatiniz | Bilgisayarınız | Yol |
|---|---|---|
| Apple Watch | Windows veya Linux | [WatchBridge](#apple-watch-windows-ile) |
| Apple Watch | Mac | [Xcode veya WatchBridge](#apple-watch-mac-ile) |
| Wear OS (Galaxy Watch4 ve sonrası, Pixel Watch vb.) | Windows, Mac veya Linux | [Android Studio veya adb](#wear-os) |

Saat uygulaması tek başına çalışmaz. Önce telefonda openTO66 kurulu, [API dosyası](API-DOSYASI.md) eklenmiş, giriş yapılmış ve dijital anahtar kurulmuş olmalıdır. API dosyasında `bluetooth` bölümü yoksa saat araca bağlanamaz.

Apple Watch yalnızca iPhone ile, Wear OS uygulaması yalnızca Android telefonla çalışır.

## Apple Watch: hazırlık

Gerekenler:

- iOS 15 veya üstü iPhone ve ona eşli, watchOS 10 veya üstü **tek** Apple Watch
- iPhone'u bilgisayara bağlayan veri kablosu
- Bir Apple hesabı. Ücretsiz hesap yeterlidir, farkı için: [Ücretsiz hesabın sınırları](#ücretsiz-hesabın-sınırları)
- Kurulacak paket (IPA)

Bu depo hazır IPA paylaşmaz; paketi kendiniz üretirsiniz. Mac gerekmez:

1. GitHub'da bu sayfanın üstündeki **Fork** ile depoyu kendi hesabınıza kopyalayın.
2. Forkunuzda **Actions** sekmesini açın ve iş akışlarını etkinleştirin.
3. Soldan **Apple**'ı seçin, **Run workflow** ile başlatın.
4. Bütün işler yeşil olunca çalışmanın sayfasındaki `openTO66-imzasiz-ipa` çıktısını indirin. İnen `.zip` dosyasını açın; içinden `openTO66-imzasiz.ipa` çıkar.

Saat uygulaması bu paketin içindedir, ayrı bir saat dosyası yoktur.

## Apple Watch: Windows ile

[WatchBridge](https://github.com/AdminZachary/WatchBridge), paketi kendi Apple hesabınızla imzalayıp önce iPhone'a, sonra saate kuran açık kaynaklı (MIT) bir programdır. Bu projeyle ve Apple ile ilgisi yoktur. openTO66 gerçek bir iPhone ve Apple Watch'a WatchBridge ile kurulmuştur. Aynı adı taşıyan başka projeler de vardır; adresin `AdminZachary/WatchBridge` olduğuna bakın.

> **Dikkat (27 Aralık 2026):** WatchBridge 0.1.9'da Apple hesabıyla giriş birçok kullanıcıda `-20970` veya `-29004` hatası veriyor. Parolanız doğru olsa da olur; sunucu değiştirmek veya sıfırlamak çoğu zaman düzeltmez. Düzeltme [yazıldı](https://github.com/AdminZachary/WatchBridge/pull/37) ama henüz bir sürümde yayımlanmadı. 0.1.9'dan yeni bir sürüm çıktıysa onu kurun.
>
> **WatchBridge'in Issues sayfasındaki yorumlarda çözüm diye verilen PowerShell komutlarını çalıştırmayın.** `iex` ve `irm` içeren bu komutlar, adresi gizlenmiş bir yerden kod indirip bilgisayarınızda çalıştırır. Giriş hatasını düzeltmek için böyle bir komut gerekmez. Çalıştırdıysanız bilgisayarı internetten ayırın, virüs taraması yapın ve parolalarınızı başka bir cihazdan değiştirin.

Aşağıdaki düğme adları 0.1.9 sürümündendir. Programın dili Türkçe seçilse de saat ekranları İngilizcedir.

### 1. Programı kurun

1. Microsoft Store'dan [Apple Devices](https://apps.microsoft.com/detail/9np83lwlpz9k) uygulamasını veya [iTunes](https://www.apple.com/itunes/)'u kurun. Windows iPhone'u bunların sürücüsüyle görür.
2. WatchBridge'in [Releases](https://github.com/AdminZachary/WatchBridge/releases/latest) sayfasından `watchbridge-windows.zip` dosyasını indirip bir klasöre çıkarın.
3. `WatchBridge.exe` dosyasını açın. Program imzasız olduğu için Windows uyarı gösterir; **Ek bilgi > Yine de çalıştır** ile geçilir. Yalnızca yukarıdaki adresten indirdiyseniz geçin.

### 2. Saatte Geliştirici Modu'nu açın

1. iPhone'u kabloyla bağlayın, kilidini açın, **Bu Bilgisayara Güven**'e dokunun.
2. WatchBridge'in solundan iPhone'un **USB** bağlantısını seçin.
3. Saatin kilidini açın ve ekranını açık tutun. **Pair Watch**'a basın, saatte çıkan güven sorusunu onaylayın.
4. **Show developer mode switch**'e basın.
5. Saatte **Ayarlar > Gizlilik ve Güvenlik > Geliştirici Modu**'nu açın. Saat yeniden başlar; açılınca çıkan soruyu onaylayın.
6. WatchBridge'de **Check again**'e basın. Durum **Confirmed on** olmalıdır.

Bu bölümde Apple hesabı istenmez. Programı kapatıp açarsanız **Pair Watch** adımını yineleyin.

### 3. İmzalayıp kurun

1. Soldan Apple hesabınızla giriş yapın. Parolanızı resmi olmayan bir programa yazdığınız için ana hesabınız yerine bu iş için açtığınız ayrı bir Apple hesabı kullanmanız daha güvenlidir. Hesabın iPhone'daki hesapla aynı olması gerekmez.
2. **Choose IPA** ile `openTO66-imzasiz.ipa` dosyasını seçin.
3. iPhone'da Wi-Fi'ı açın, iki cihazı da kilitsiz ve yan yana tutun.
4. **Sign and install**'a basın. Paket önce iPhone'a, sonra saate aktarılır. Saate aktarım yavaştır; **Installation complete** yazana kadar kabloyu çekmeyin.

### 4. Açın

1. iPhone'da **Ayarlar > Genel > VPN ve Aygıt Yönetimi** altında Apple hesabınıza dokunup **Güven** deyin.
2. iOS 16 ve üstünde iPhone'da da **Ayarlar > Gizlilik ve Güvenlik > Geliştirici Modu** açık olmalıdır.
3. openTO66'yı önce iPhone'da, sonra saatte açın ve [kurulumdan sonra](#kurulumdan-sonra) bölümüne geçin.

### Ücretsiz hesabın sınırları

| | Ücretsiz Apple hesabı | Ücretli geliştirici hesabı |
|---|---|---|
| Uygulamanın çalışma süresi | 7 gün | 1 yıl |
| Cihaz başına bu yolla kurulu uygulama | 3 | Bu sınır yok |
| Uygulama kimliği | 7 günde 10 | Bu sınır yok |

openTO66 tek kurulumda en çok dört uygulama kimliği kullanır: iPhone uygulaması, widget'ı, saat uygulaması ve kadranı.

Süre dolunca uygulama açılmaz. **Silmeden**, aynı Apple hesabı ve aynı IPA ile 3. adımı yineleyin. Uygulamayı silerseniz saatteki anahtar da gider ve yeniden kurmanız gerekir. WatchBridge'in otomatik yenilemesi yalnızca iPhone uygulamaları içindir, saati yenilemez.

## Apple Watch: Mac ile

Üç yol vardır:

- **Xcode:** Kodu değiştirecekseniz bunu seçin. Adımlar: [IOS.md](IOS.md#macte-derlemek). Ücretsiz hesapta `dev.opento66.app` kimliği başkası tarafından alınmış olabilir; o zaman aynı bölümde anlatıldığı gibi kendi kimliğinizi kullanın. Saatteki Geliştirici Modu seçeneği, iPhone kabloyla bağlıyken Xcode'da **Window > Devices and Simulators** açılınca görünür.
- **WatchBridge:** Hazır bir IPA'yı Xcode kurmadan yükler. Releases sayfasından Apple işlemcili Mac için `arm64`, Intel için `x86_64` adlı `.dmg` dosyasını indirin. İlk açılışta macOS engellerse **Sistem Ayarları > Gizlilik ve Güvenlik > Yine de Aç** deyin. Sürücü gerekmez; gerisi [Windows'taki 2. adımdan](#2-saatte-geliştirici-modunu-açın) itibaren aynıdır.
- **TestFlight:** Ücretli geliştirici hesabı ister. Xcode'da **Product > Archive** ile yüklediğiniz sürüm 90 gün çalışır, saate de kurulur ve Geliştirici Modu gerekmez.

**Linux:** WatchBridge'in `.deb` ve `.rpm` paketleri vardır. `usbmuxd` servisi çalışıyor olmalıdır: `sudo systemctl enable --now usbmuxd`.

Yalnızca iPhone uygulamasını kuracaksanız Sideloadly veya SideStore gibi araçlar da kullanılabilir. Belgelerinde Apple Watch kurulumu geçmediği için saat için önerilmez.

## Apple Watch: sorun çıkarsa

| Belirti | Yapılacak |
|---|---|
| WatchBridge iPhone'u görmüyor, `usbmuxd` hatası | Apple Devices veya iTunes kurulu mu bakın. PowerShell'de `Get-Service "Apple Mobile Device Service"` yazınca **Running** görünmelidir. Kabloyu ve güven onayını yineleyin |
| `Multiple paired Watches found` | WatchBridge iPhone'a eşli tek saat ister. Saati kapatmak yetmez; kullanmadığınız saatin eşlemesini iPhone'daki Watch uygulamasından kaldırın. Bu işlem o saati sıfırlar |
| Geliştirici Modu saatte görünmüyor | **Show developer mode switch**'e yeniden basın. Olmazsa saati ve iPhone'u yeniden başlatıp **Pair Watch**'tan başlayın |
| Apple hesabına giriş hatası (`-20970`, `-29004`) | 0.1.9 sürümünün bilinen sorunudur, [yukarıdaki uyarıya](#apple-watch-windows-ile) bakın. Daha yeni sürüm varsa kurun. Üst üste denemeyin, Apple hesabı geçici olarak kilitleyebilir |
| Apple hesabına giriş hatası (403, 503) | WatchBridge'i güncelleyin. Ayarlardaki **Anisette Sunucusu**'nu değiştirin, **Anisette verilerini sıfırla** deyip programı yeniden açın |
| `AppexBundleMissingClassOrStoryboard` | iPhone'da iOS 15 var. Pakette kadran parçası çıkarılmalıdır: [IOS.md](IOS.md#ios-15e-kurulum-hatası). Windows'ta 7-Zip ile `.ipa` dosyasını açıp `Payload/Runner.app/Watch/OpenTo66Watch.app/PlugIns` içindekileri silebilirsiniz |
| iPhone'a kuruldu, saate kurulmadı | Saati şarja takın, ekranını açık tutun, iPhone'un yanına koyun ve **Sign and install**'ı yineleyin |
| Uygulama birkaç gün sonra açılmıyor | 7 günlük süre dolmuştur. Silmeden üstüne kurun |
| Kadranda yüzde yerine araç simgesi var | İmzalayan araç saate ortak alan izni vermemiştir. Uygulama ve anahtar etkilenmez |

WatchBridge'in kendi hataları için: [WatchBridge Issues](https://github.com/AdminZachary/WatchBridge/issues).

## Wear OS

Wear OS uygulaması emülatörde denendi, **gerçek saatte henüz denenmedi**. Kurarsanız sonucu [araç denemesi](https://github.com/krmxra1n/openTO66/issues/new/choose) olarak yazmanız çok yardımcı olur.

Gerekenler:

- Android telefon ve ona eşli, Wear OS 3 (Android 11) veya üstü saat. Galaxy Watch3 ve öncesi (Tizen), Huawei ve Wear OS olmayan Xiaomi, Amazfit saatler desteklenmez
- Bilgisayarda [Android Studio](https://developer.android.com/studio) ve [Flutter](https://docs.flutter.dev/get-started/install)
- Saat ve bilgisayar aynı Wi-Fi ağında

Apple tarafındaki gibi süre sınırı yoktur; kurulan uygulama silinene kadar çalışır.

### 1. İki uygulamayı da aynı bilgisayarda derleyin

Telefon ve saat uygulaması **aynı imzayı** taşımazsa birbirini görmez. İkisi de bilgisayarınızdaki hata ayıklama anahtarıyla imzalandığı için aynı bilgisayarda derlemek yeterlidir. Telefondaki uygulama başka bir bilgisayarda derlendiyse onu kaldırıp buradan yeniden kurun; dijital anahtarı da yeniden kurmanız gerekir.

Windows, PowerShell:

```powershell
cd C:\
git clone https://github.com/krmxra1n/openTO66.git
cd openTO66
flutter pub get
flutter build apk --release --split-per-abi
$env:JAVA_HOME = "$env:ProgramFiles\Android\Android Studio\jbr"
$env:ANDROID_HOME = "$env:LOCALAPPDATA\Android\Sdk"
cd wear
.\gradlew.bat :app:assembleDebug
```

Mac ve Linux'ta son satır `./gradlew :app:assembleDebug` olur; `JAVA_HOME` ve `ANDROID_HOME` kendi kurulumunuzu göstermelidir.

| Uygulama | Dosya |
|---|---|
| Telefon | `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk` |
| Saat | `wear/app/build/outputs/apk/debug/app-debug.apk` |

Saatte **debug** paketini kullanın; `release` paketi imzasız çıkar ve kurulmaz.

### 2. Saatte kablosuz hata ayıklamayı açın

1. Geliştirici seçeneklerini açın:
   - Galaxy Watch: **Ayarlar > Saat hakkında > Yazılım bilgileri**, **Yazılım sürümü**'ne 5 kez dokunun.
   - Diğerleri: **Ayarlar > Sistem > Hakkında**, **Derleme numarası**'na 7 kez dokunun.
2. **Ayarlar > Geliştirici seçenekleri**'nde **ADB hata ayıklama**'yı, sonra **Kablosuz hata ayıklama**'yı açın. Sorulursa **Bu ağda her zaman izin ver** deyin.
3. Galaxy Watch'ta aynı menüden **Otomatik Wi-Fi'ı kapat**'ı da açın; yoksa bağlantı yarıda kesilebilir.

Menü adları saate ve sürüme göre biraz değişir.

### 3. Saate kurun

`adb`, Android Studio ile gelir: `%LOCALAPPDATA%\Android\Sdk\platform-tools`. O klasörde bir PowerShell penceresi açın.

1. Saatte **Kablosuz hata ayıklama > Yeni cihaz eşle**'ye dokunun. Bir IP adresi, bağlantı noktası ve 6 haneli kod görünür. Bu numaralarla eşleştirin ve sorulunca kodu yazın:

   ```powershell
   .\adb pair 192.168.1.50:37123
   ```

2. Saatte bir önceki ekrana dönün. **Kablosuz hata ayıklama** başlığının altında bağlantı noktası **farklı** bir adres yazar. Bağlanmak için onu kullanın:

   ```powershell
   .\adb connect 192.168.1.50:41235
   ```

3. Saat paketini kurun. `-s` ile saatin adresini verin ki telefona kurulmasın:

   ```powershell
   .\adb -s 192.168.1.50:41235 install -r C:\openTO66\wear\app\build\outputs\apk\debug\app-debug.apk
   ```

4. **Success** yazınca saatte **Kablosuz hata ayıklama**'yı kapatın.

Telefon paketini kabloyla (`.\adb devices` ile telefonun adını bulup `-s` ile) veya dosyayı telefona kopyalayarak kurabilirsiniz.

**Komut yazmadan:** Android Studio'da `wear` klasörünü açın, cihaz listesinden **Pair Devices Using Wi-Fi** ile saati ekleyin ve yeşil **Run** düğmesine basın.

### Wear OS'ta sorun çıkarsa

| Belirti | Yapılacak |
|---|---|
| `adb pair` veya `connect` bağlanamıyor | İki cihaz aynı ağda mı, saatin Wi-Fi'ı açık mı bakın. Eşleştirme ve bağlanma numaralarını karıştırmayın. Kablosuz hata ayıklamayı kapatıp açın, `.\adb kill-server` ve `.\adb start-server` çalıştırın. Misafir ağları cihazların birbirini görmesini engelleyebilir |
| `more than one device/emulator` | Komuta `-s <saatin adresi>` ekleyin |
| `INSTALL_FAILED_UPDATE_INCOMPATIBLE` | Saatte başka imzalı eski bir sürüm var. Önce kaldırın: `.\adb -s <saatin adresi> uninstall dev.opento66.app` |
| `failed to find target` veya lisans hatası | `flutter doctor --android-licenses` çalıştırıp hepsini kabul edin, sonra yeniden derleyin |
| `INSTALL_FAILED_OLDER_SDK` | Saat Wear OS 3'ten eski, desteklenmez |
| Telefon saati görmüyor | İki paketin imzası aynı mı bakın: `apksigner verify --print-certs <dosya>.apk` çıktısındaki SHA-256 değerleri aynı olmalıdır |
| `Unable to establish loopback connection` | [wear/README.md](../wear/README.md#derleme-ve-test) içindeki kısa geçici klasör ayarını kullanın |

## Kurulumdan sonra

1. Telefonda openTO66'yı açın; giriş yapılmış ve dijital anahtar kurulmuş olmalıdır.
2. Saat telefonun yanındayken saat uygulamasını açın ve Bluetooth iznini verin. Saat kendi anahtarını üretir, telefon onun için sertifika alır. Bunun için telefonda internet gerekir.
3. Telefonda **Diğer > Akıllı saat** sayfasında **Saatteki anahtar** ve bitiş tarihi görünmelidir.
4. Araç park halindeyken yanına gidin, fiziksel anahtarınız yanınızda olsun. İlk bağlantıda araç ekranında **Araç > Güvenlik > Erişim cihazı** bölümünden **Bağlan**'a dokunun ve gösterilen kodu saate girin.

Bundan sonra saat araca kendisi bağlanır. Saat ile telefonun görev paylaşımı: [SAAT.md](SAAT.md).
