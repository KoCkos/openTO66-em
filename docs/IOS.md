# iPhone ve Apple Watch

iPhone uygulaması, ana ekran widget'ları, saat uygulaması ve kadran aynı projededir: `ios/Runner.xcodeproj`. Ayrıca hedef eklemeniz gerekmez. En düşük sürümler: iOS 15 ve watchOS 10.

| Hedef | Klasör | Kimlik |
|---|---|---|
| Runner | `ios/Runner` | `dev.opento66.app` |
| OpenTo66Widget | `ios/OpenTo66Widget` | `dev.opento66.app.widget` |
| OpenTo66Watch | `ios/OpenTo66Watch/App` | `dev.opento66.app.watchkitapp` |
| OpenTo66Face | `ios/OpenTo66Watch/Widget` | `dev.opento66.app.watchkitapp.widget` |

## Mac'te derlemek

1. `flutter pub get` ve `flutter build ios --config-only` çalıştırıp `ios/Runner.xcworkspace` dosyasını Xcode'da açın.
2. Dört hedefte de **Signing & Capabilities** altında kendi takımınızı seçin.
3. **App Groups** altında `group.dev.opento66.shared` grubunu açın. Başka bir ad kullanırsanız uygulama onu imza profilinden kendisi okur; ayrıntı: [WIDGETLAR.md](WIDGETLAR.md#iphoneda-ortak-alan-adı).
4. Runner'ı bir iPhone'da çalıştırın. Saat uygulaması iPhone uygulamasının içindedir ve eşli saate onunla birlikte kurulur.

Uygulama kimliğini değiştirirseniz `ios/OpenTo66Watch/Info.plist` içindeki `WKCompanionAppBundleIdentifier` ve iki Xcode projesindeki diğer kimlikler de aynı önekle değişmelidir.

`ios/OpenTo66Watch/App` veya `ios/OpenTo66Watch/Widget` altına yeni bir dosya eklerseniz onu `Runner.xcodeproj` içindeki hedefe de ekleyin. `ios/OpenTo66Watch/OpenTo66Watch.xcodeproj` klasörleri kendisi tarar, Runner taramaz.

## Mac olmadan derlemek

Bu depo hazır IPA paylaşmaz. GitHub'ın Mac'lerinde kendi paketinizi üretebilirsiniz:

1. Depoyu kendi hesabınıza forklayın ve forkunuzun **Actions** sekmesinde iş akışlarını açın.
2. **Apple > Run workflow** ile başlatın.
3. Bitince çalışmanın sayfasındaki `openTO66-imzasiz-ipa` çıktısını indirin.
4. Telefona ve saate kurmak için kendi Apple hesabınızla imzalayın. Windows'ta nasıl yapılacağı: [SAAT-KURULUM.md](SAAT-KURULUM.md#apple-watch-windows-ile).

Forkunuz herkese açıksa bu çıktıyı GitHub'a giriş yapmış herkes indirebilir.

İş akışı ayrıca saat uygulamasını simülatörde açıp bütün düğmeleri dener. Bu iş geçmeden paketi saate kurmayın: sorunsuz derlenen bir sürüm saatte açılmayabilir.

## iOS 15'e kurulum hatası

Paketi iOS 15 yüklü bir telefona kurarken şu hata çıkabilir:

```text
AppexBundleMissingClassOrStoryboard (... Watch/OpenTo66Watch.app/PlugIns/OpenTo66Face.appex ...)
```

iOS 15, saat uygulamasının içindeki kadran uzantısını tanımaz. İmzalamadan önce bu parçayı paketten çıkarın:

```bash
zip -d openTO66-imzasiz.ipa "Payload/Runner.app/Watch/OpenTo66Watch.app/PlugIns/*"
```

Saat uygulaması aynen çalışır, yalnızca kadran kısayolları olmaz. Bu hâli henüz bir iOS 15 telefonda denenmedi. Yine hata çıkarsa iPhone widget'larını da çıkarın:

```bash
zip -d openTO66-imzasiz.ipa "Payload/Runner.app/PlugIns/*"
```

İki parçası da çıkarılmış paket iOS 15'e sorunsuz kuruldu.

## Bilinmesi gerekenler

- **Siri ve Kestirmeler** (iOS 16 ve üzeri): eylemler, cümleler ve nasıl değiştirileceği [SIRI.md](SIRI.md) içinde.
- **İlk eşleştirmede araç bulunamıyorsa:** araç uyanıkken içinde olun, üreticinin uygulamasını tamamen kapatın, araç telefonun Bluetooth ayarlarında kayıtlıysa kaldırıp yeniden deneyin. Bazı iPhone'larda kurulumun "Araç aranıyor" adımında kaldığı bildirildi; nedeni **kesinleşmedi**. Aramayı genişleten değişiklikler yalnız otomatik testlerden geçti, **gerçek iPhone'da denenmedi**. Sorun sürerse teşhis günlüğündeki `arama bitti` satırı kaç cihaz görüldüğünü ve eşleşip eşleşmediğini gösterir (yalnız sayılar).
- **Bluetooth izni:** iOS'ta tek bir izin vardır ve [BluetoothAccessPlugin.swift](../ios/Runner/BluetoothAccessPlugin.swift) ister.
- **Eski sürümlerde giriş:** Yeni web özellikleri kullanan giriş sayfaları iOS 15.4 öncesinde boş kalabilir. O sürümlerde sayfa, eksik özellikleri tamamlayan uygulama içi pencerede açılır ([LegacyLoginPlugin.swift](../ios/Runner/LegacyLoginPlugin.swift)). Yazdıklarınız okunmaz, çerezler pencere kapanınca silinir.
- **Klima süresi ve zamanlama:** iOS uygulamanın arka planda saatle komut göndermesine izin vermez. Uygulama açıkken Android'deki gibi çalışır; arkadayken yalnızca "dokunun" hatırlatması gelir, dokunmak komut göndermez. **Gerçek iPhone'da denenmedi.**
- **Simülatörde** Bluetooth ve Secure Enclave yoktur; saat uygulaması orada örnek araçla denenir.
