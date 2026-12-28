# API dosyasını uygulamaya gömmek

Normalde API dosyası telefonda elle eklenir. Uygulamayı kendiniz derliyorsanız dosyayı koda gömebilirsiniz: uygulama açılınca doğrudan giriş ekranı gelir, dosya seçmek gerekmez.

Bu repo gerçek bir API dosyası içermez ve nereden bulunacağını söylemez. Dosyanın biçimi: [API-DOSYASI.md](API-DOSYASI.md).

## Önce bilin

- **Gömülü hâli herkese açık bir yere koymayın.** Değişikliği herkese açık bir repoya veya forka göndermeyin; GitHub'da herkese açık bir reponun forku da açıktır. Derlediğiniz APK veya IPA'yı paylaşırsanız dosya da onunla birlikte gider, paketten çıkarılabilir.
- **Dosyaya güvenin.** Giriş sayfasını ve oturum bilgisinin gideceği sunucuları bu dosya belirler. Gömünce uygulama adresleri artık onaylatmaz.
- **Yapay zekâya verdiğiniz dosya o hizmete gönderilir.** Dosyada parola, oturum anahtarı veya kişisel bilgi olmadığından emin olun.
- **Sunucu değişirse** yeni dosyayla gömüp yeniden derlemeniz gerekir.

Saat uygulamalarında bir şey yapılmaz: telefon Bluetooth bilgisini saate kendisi gönderir.

## Prompt

Repoyu bilgisayarınıza indirin. API dosyasını repo klasörünün **dışında** tutun. Repo klasöründe dosya okuyup yazabilen bir kodlama asistanına API dosyasını ve şu metni verin:

```text
Bu repo openTO66 adlı Flutter uygulaması. Uygulama sunucu bilgilerini normalde
kullanıcının telefonda seçtiği bir JSON dosyasından okur. Sana verdiğim API
dosyasını koda gömmeni istiyorum: uygulama açılınca dosya sormadan giriş
ekranı gelsin.

API dosyası: [ekte / DOSYANIN TAM YOLU]

Önce docs/API-DOSYASI.md, lib/src/core/api_profile.dart ve lib/main.dart
dosyalarını oku. Dosyadaki değerleri tahmin etme, değiştirme, tamamlama;
yanıtlarında ve kayıtlarda da yazma.

1. Dosyayı denetle. "format" değeri "opento66-api", "version" değeri 1 olmalı ve
   ApiProfile.parse dosyayı hatasız okumalı. Okumuyorsa dur ve hangi alanın
   hatalı olduğunu söyle. "bluetooth" bölümü yoksa dijital anahtarın
   çalışmayacağını söyle ve devam edeyim mi diye sor.

2. lib/src/core/embedded_api.dart dosyasını oluştur. İçinde yalnızca şu sabit
   olsun; JSON'u olduğu gibi, ham metin olarak yaz:
     const String embeddedApiJson = r'''
     { ... dosyanın tamamı ... }
     ''';

3. lib/src/core/api_profile.dart içindeki ApiProfileStore'a şu alanı ekle:
     /// Koda gömülü API dosyası; testler null yapar.
     static String? embedded = embeddedApiJson;
   load() önce embedded değerini, o null ise telefondaki kaydı okusun. Gömülü
   değer okunduğunda teşhis günlüğü logApiFile(profile, 'gömülü') ile yazılsın. main.dart,
   background_entry.dart ve watch_wake.dart zaten load() kullanır; onlara
   dokunma. ApiProfile.parse'taki denetimleri kaldırma veya gevşetme.

4. Dosya seçme arayüzünü gizle. lib/src/ui/settings_screen.dart içindeki "API"
   başlığı ve satırı yalnızca ApiProfileStore.embedded == null ise görünsün.
   Giriş ekranına dokunma; profil hazır olduğu için "Bağımsız giriş" düğmesi
   kendiliğinden gelir. API sayfasının kodunu silme.

5. Android dönüş adresi. JSON'daki auth.callbackScheme değeri "superapp" değilse
   android/app/src/main/AndroidManifest.xml içindeki android:scheme="superapp"
   ve ios/Runner/Info.plist içindeki CFBundleURLSchemes değerini onunla
   değiştir. "superapp" ise ikisine de dokunma.

6. Testler. test/flutter_test_config.dart içinde, testMain çağrılmadan önce
   ApiProfileStore.embedded = null yap; böylece var olan testler eskisi gibi
   docs/api-ornek.json ile çalışır. test/core/api_profile_test.dart içindeki
   "uygulama kodunda sunucu adresi veya API yolu yok" testinde yalnızca
   embedded_api.dart dosyasını atla. Aynı dosyaya şu testi ekle: embedded
   geçici olarak embeddedApiJson yapılınca, kayıt boşken load() gömülü profili
   veriyor. Testler sunucu adresi yazdırmasın.

7. Denetle: "dart format lib test", "flutter analyze" ve
   "flutter test -x screenshot" hatasız bitmeli. Testi silerek geçirme.

8. Commit ve push yapma. "git remote -v" çıktısına bak: uzak repo herkese açıksa
   bu değişikliğin oraya gönderilmemesi gerektiğini bana hatırlat. Repo klasörüne
   JSON dosyasının bir kopyasını bırakma.

Bitince değişen dosyaları, test sonucunu ve derleme komutunu yaz. Sunucu
adreslerini özete yazma.
```

## Sonra

Telefonda eski sürüm kuruluysa önce uygulamadan çıkış yapın, sonra yenisini üstüne kurun. Eski oturumun başka bir sunucuya gönderilmesini bu önler.

```bash
flutter build apk --release --split-per-abi
```

**iPhone için GitHub'da derliyorsanız** herkese açık fork kullanmayın; oluşan IPA'yı GitHub'a giriş yapmış herkes indirebilir. Bunun yerine:

1. Kendi hesabınızda **private** bir repo açın ve kodu oraya gönderin.
2. `.github/workflows/apple.yml` içindeki iki `github.event.repository.fork` koşulunu silin. Private kopya fork sayılmadığı için bu koşul IPA'yı üretmeyi atlar.
3. **Actions > Apple > Run workflow** ile derleyin. Private repolarda Mac dakikaları ücretsiz kotanızdan hızlı düşer.

Geri dönmek için `ApiProfileStore.embedded` değerini `null` yapıp `embedded_api.dart` dosyasını silin; dosya seçme satırı yeniden görünür.
