# Siri ve Kestirmeler

iPhone'da (iOS 16 ve üzeri) on eylem Siri'ye söylenebilir ve Kestirmeler uygulamasında kullanılabilir. Uygulamanın en düşük sürümü yine iOS 15'tir; orada bu eylemler görünmez.

> **Denenmedi:** Swift tarafı hiç derlenmedi ve hiçbir telefonda çalıştırılmadı. Yalnızca Dart tarafı testlerle, Swift ve proje dosyaları ise metin taramasıyla denetlendi.

## Eylemler

| Kestirmeler'deki adı | İç adı | Ne yapar | Yol | Telefonun kilidi |
| --- | --- | --- | --- | --- |
| Klimayı aç | `klimaAc` | Klimayı açar. İsteğe bağlı **Sıcaklık** (16–30 derece); verilmezse uygulamadaki hedef | İnternet | Gerekmez |
| Klimayı kapat | `klimaKapat` | Klimayı kapatır | İnternet | Gerekmez |
| Batarya durumu | `bataryaDurumu` | Yüzde ve menzil | İnternet, yoksa son bilinen değer | Gerekmez |
| Şarj ne zaman biter | `sarjBitisi` | Uygulamadaki hedef yüzdeye tahmini bitiş saati | İnternet | Gerekmez |
| Aracı kilitle | `kilitle` | Kilitler | Bluetooth | Gerekmez |
| Kilidi aç | `kilitAc` | Kilidi açar | Bluetooth | **Açılmalı** |
| Bagajı aç | `bagajAc` | Bagajı açar | Bluetooth | **Açılmalı** |
| Bagajı kapat | `bagajKapat` | Bagajı kapatır | Bluetooth | Gerekmez |
| Aracı çalıştır | `aracCalistir` | Önce "Araç çalıştırılsın mı?" diye sorar | Bluetooth | **Açılmalı** |
| Araç durumu | `aracDurumu` | Biliniyorsa kilit, iç ve batarya sıcaklığı | İnternet, kilit için bağlantı | Gerekmez |

Kilit durumu yalnızca Bluetooth bağlantısı o anda açıksa bilinir; Siri sormak için bağlanmaz.

## Cümleler

Her cümlede uygulamanın adı geçmek zorundadır (Apple kuralı). Tam liste [SiriIntents.swift](../ios/Runner/SiriIntents.swift) içindedir; örneğin "openTO66 ile aracı ısıt", "openTO66 klimasını 22 derece yap", "openTO66 şarjı kaç", "openTO66 ile aracı kilitle".

Uygulama adı yerine "Elektrikli aracımı", "Elektrikli aracım" ya da "Arabamı" denebilsin diye [Info.plist](../ios/Runner/Info.plist) içine `INAlternativeAppNames` yazılmıştır; böylece "Elektrikli aracımı ısıt" demek hedeflenir. **Siri'nin bu adları uygulama kısayollarında kabul edip etmediği doğrulanmadı.** Kesin yol, Kestirmeler uygulamasında eylemi içeren bir kestirme oluşturup adını söylemek istediğiniz cümle yapmaktır.

## Kestirmeler ve otomasyon

Menü adları iOS sürümüne göre biraz değişebilir.

### Kendi cümlenizle söylemek

Kestirmenin adı, Siri'ye söylenecek cümledir.

1. Kestirmeler uygulamasında sağ üstteki **+** düğmesine dokunun.
2. **İşlem Ekle** deyip `openTO66` arayın, **Klimayı aç** işlemini seçin, isterseniz **Sıcaklık** verin.
3. Üstteki **Yeni Kestirme** adına dokunup **Adını Değiştir** deyin ve cümleyi yazın: `Elektrikli aracımı ısıt`.
4. **Bitti** deyin, kestirmeyi bir kez dokunarak deneyin. Sonra "Hey Siri, elektrikli aracımı ısıt" deyin.

### Her sabah klimayı açtırmak

1. **Otomasyon** sekmesinde **+** düğmesine dokunun, sorarsa **Kişisel Otomasyon Yarat**'ı seçin.
2. **Günün Belirli Bir Saati**'ni seçin, kalkıştan yaklaşık 13 dakika öncesini verin, **Yinele** kısmından günleri seçin.
3. Onay istemeden çalışmasını seçin (**Hemen Çalıştır** ya da **Çalıştırmadan Önce Sor** kapalı).
4. **Klimayı aç** işlemini ekleyip kaydedin.
5. Aynısından üç dakika sonrasına bir tane daha kurun.

İkinci otomasyon uyuyan araç içindir: ilk komutun aracı uyandırması, ikincinin klimayı açması hedeflenir. İlki kabul edildiyse ikinci komut araca gönderilmez. Bu yöntem araçta **henüz denenmedi**.

Alarm durdurulunca, bir yerden ayrılınca ya da varınca da aynı işlemler çalıştırılabilir. Kilit açma, bagaj açma ve çalıştırmayı otomasyona koymayın; telefon kilitliyken zaten çalışmazlar.

## Dosyalar

| Dosya | Görevi |
| --- | --- |
| `ios/Runner/SiriIntents.swift` | Eylemler, sıcaklık listesi, cümleler, kilit kuralları |
| `ios/Runner/SiriBridge.swift` | İsteği Dart'a taşır, süreyi tutar, her durumda cevap verir |
| `ios/Runner/WatchInbox.swift` | Ekransız motoru açar ve kapatır (saat ile ortak) |
| `ios/Runner/tr.lproj/AppShortcuts.strings` | Cümlelerin Türkçe kaydı |
| `lib/src/siri/siri_actions.dart` | Her eylemin işi ve söylenen cümleler |
| `lib/src/siri/siri_bridge.dart` | `dev.opento66/siri` kanalı |
| `lib/src/siri/siri_screen.dart` | Ayarlar > Siri ve Kestirmeler ekranı |
| `lib/src/watch/watch_wake.dart` | Ekransız açılış (`siriMain`, `watchWakeMain`) |
| `test/siri/` | Testler |

## Veri akışı

1. Siri eylemin `perform()` işlevini çağırır. Uygulama ekrana gelmez (`openAppWhenRun = false`).
2. `SiriBridge`, uygulamanın kendi motoru çalışıyorsa isteği ona verir. Uygulama ekransız açıldıysa 1,5 saniye bekler, sonra `siriMain` ile küçük bir motor açar.
3. Dart hazır olunca `ready` der; Swift `run {action, temperature, deadline}` gönderir.
4. `SiriActions.run` işi uygulamadaki sağlayıcılarla yapar ve `{ok, speech}` döndürür.
5. Siri cümleyi söyler; ekransız motor kapatılır.

Ekransız motor tektir. Saat için açılmış motor varsa Siri onu kullanır; Siri'nin açtığı motor saati de dinler. Böylece iki ekransız motor aynı anda Bluetooth'u ve oturumu (yenileme anahtarını) kullanmaz. Siri isteği sürerken uygulama açılırsa ekransız motor istek bitene kadar (en çok 24 saniye) yaşar; bu kısa sürede iki motor birlikte çalışır.

## Süre sınırı

iOS arka plandaki uygulamaya yaklaşık 30 saniye verir. Dart'a 20 saniye tanınır, Swift en geç 24. saniyede cevap verir. Sonuçları:

- Uyuyan araç klimaya bu sürede yanıt vermeyebilir. Siri "uykuda görünüyor" der. Ekransız motor kapanınca yeniden denemeler de durur; uygulamanın kendi motoru kullanıldıysa klimanın 4 dakikalık sınırı içinde sürebilir.
- Bluetooth komutu, son süreye 6 saniyeden az kaldıysa gönderilmez. Geç kurulan bağlantı yalnızca bırakılır.
- Araç komutu bir kez gider, yinelenmez.

## Güvenlik kuralları

- Siri ya da kullanıcının kendi kurduğu otomasyon, kullanıcının komutudur.
- Onaylanmayan şey "oldu" diye söylenmez. Kilit komutunda araç durumu gelmezse yalnızca "komutu araç onayladı" denir.
- 15 dakikadan eski bilginin yaşı söylenir.
- Siri'den eşleştirme ve anahtar kurulumu başlatılmaz; yalnızca daha önce bağlanılan araca bağlanılır.
- Kilit açma, bagaj açma ve çalıştırma `.requiresLocalDeviceAuthentication` ister: eylemi çalıştıran cihazın kilidi açılmalıdır.
- Aynı klima komutu 10 dakika içinde yeniden istenirse gönderilmez ("Klima komutu az önce gönderildi, araç uyguluyor."). Araç 5 dakikadan sonra tersini bildiriyorsa ya da uygulamadan başka bir istek verildiyse gönderilir. Uygulama kapalıyken araçtan yapılan bir değişiklik ilk 5 dakikada fark edilmeyebilir.
- Kayda yalnızca eylem adı, sonuç ve süre yazılır (`SİRİ`).
- Oturum, anahtar ve sertifika `AfterFirstUnlock…ThisDeviceOnly` ile saklanır; telefon açıldıktan sonra bir kez kilidi açıldıysa kilitliyken de okunur.
- "Otomatik kilit" bağlantıyı tutuyorsa Siri bağlantıyı bırakmaz. Uygulama kapalıyken Siri ile açılan kilit bu özellikle kendiliğinden kilitlenmez.

## Cümle eklemek ya da değiştirmek

1. `SiriIntents.swift` içinde ilgili `AppShortcut` listesine cümleyi yazın; `\(.applicationName)` içermeli.
2. Aynı cümleyi `tr.lproj/AppShortcuts.strings` dosyasına ekleyin: `\(.applicationName)` yerine `${applicationName}`, `\(\.$temperature)` yerine `${temperature}`. İki taraf aynı olmalı.
3. Ekrandaki örneklerden biri değiştiyse `siri_screen.dart` dosyasını güncelleyin.
4. `flutter test test/siri` çalıştırın.

## Yeni eylem eklemek

Apple uygulama başına en çok **10** kısayola ve tek `AppShortcutsProvider`'a izin verir. On tanesi doludur: yeni bir eylem için ya birini kaldırın ya da yeni eylemi `AppShortcut` listesine koymadan yalnızca `AppIntent` olarak tanımlayın (Kestirmeler'de görünür, hazır cümlesi olmaz; statik testteki sayıları güncelleyin).

1. `siri_actions.dart`: `SiriAction` içine adı ekleyin, `_run` içinde işini yazın.
2. `SiriIntents.swift`: aynı adı `SiriBridge.shared.run("…")` ile çağıran bir `AppIntent` yazın, `authenticationPolicy` seçin. Aracı açan ya da hareket ettiren her eylem kilit istemelidir.
3. Cümleleri yukarıdaki gibi ekleyin ve test yazın.

## Ad ve takma adlar

Uygulama adı `Info.plist` içindeki `CFBundleDisplayName` alanıdır. Takma adlar `INAlternativeAppNames` dizisindedir; en çok 3 tane yazın. Adı değiştirirseniz `siri_screen.dart` içindeki örnekleri ve metni de değiştirin.

## Denemek

Gerçek bir iPhone gerekir (simülatörde Bluetooth ve Secure Enclave yoktur):

1. Uygulamayı kurun, giriş yapın, araca bir kez Bluetooth ile bağlanın.
2. Kestirmeler uygulamasında openTO66 eylemlerinin göründüğünü kontrol edin.
3. Her eylemi önce Kestirmeler'den, sonra sesle deneyin; uygulama açıkken, kapalıyken ve telefon kilitliyken ayrı ayrı.
4. Ayarlar > Teşhis günlüğünde `SİRİ` satırlarına bakın.

## Denenmeyenler

- Swift kodu derlenmedi; telefonda hiçbir şey denenmedi.
- Takma adların ve Türkçe cümlelerin Siri tarafından tanınması.
- Ekransız motorda Bluetooth bağlantısı ve kilitli telefonda anahtarla imzalama.
- Ek bir yetki (entitlement) gerekmediği düşünülüyor, ama ücretsiz hesapla imzalamada eylemlerin görünüp görünmediği doğrulanmadı.
