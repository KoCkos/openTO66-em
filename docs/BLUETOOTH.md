# Bluetooth protokolü

Araç ile telefon veya saat arasındaki Bluetooth Low Energy (BLE) konuşmasını anlatır. Hedef, bu belgeyle protokolü başka bir dilde de yazabilmenizdir. Repoda üç karşılığı vardır: Dart ([lib/src/ble/](../lib/src/ble/)), Swift ([Core/…/BLE/](../ios/OpenTo66Watch/Core/Sources/OpenTo66WatchCore/BLE/)) ve Kotlin ([core/…/ble/](../wear/core/src/main/kotlin/dev/opento66/wear/core/ble/)).

## Bilgilerin güvenilirliği

| İşaret | Anlamı |
|---|---|
| **Gözlendi** | Resmi uygulamanın Bluetooth trafiğinde bu biçimde görüldü |
| **Varsayım** | İncelemeden çıkarıldı, gerçek trafikle doğrulanmadı |

Aşağıda aksi yazmıyorsa bilgi gözlenmiştir. Bu protokol iPhone ve Apple Watch uygulamasıyla gerçek araçta çalıştı. Android telefon ve Wear OS tarafı yalnızca sahte araçla test edildi.

## Bağlantı

Aracın adı ve bağlantı kimlikleri bu repoda yoktur; [API dosyasının](API-DOSYASI.md) `bluetooth` bölümünden okunur.

| Değer | |
|---|---|
| Cihaz adı | `namePrefix` ile başlar |
| Servis | `service` |
| Komut karakteristiği | `command` |
| Durum karakteristiği | `status` |
| MTU | 247 |

1. Adı bu önekle başlayan ya da reklamında aracın servis UUID'sini yayınlayan cihazı arayın. Taramayı servis UUID'siyle filtrelemeyin; reklam paketinde bulunduğu doğrulanmadı. Telefona zaten bağlı bir cihaz (örneğin üreticinin uygulaması bağlıyken) iOS taramasında görünmeyebilir; telefon uygulaması iOS'ta önce servisi sunan bağlı cihazları sorar (`retrieveConnectedPeripherals`). iOS ve watchOS'ta daha önce bağlanılan cihaza, saklanan kimliğiyle taramadan bağlanılabilir.
2. Cihaz araçla eşleşmemişse eşleştirin. Kod, şasi numarasının **son 6 hanesidir** ve telefonun (saatte saatin) Bluetooth eşleştirme penceresine girilir. Telefonu ilk kez eşleştirirken aracın ekranında **Araç > Güvenlik > Erişim cihazı** bölümünden **Bağlan**'a da dokunulmalıdır. Telefon ve saat araçla ayrı ayrı eşleşir. Pencereyi işletim sistemi, korumalı bir karakteristiğe abone olununca açar. Kod girilebilecek ilk bağlantıda el sıkışmaya 20 saniye yerine 90 saniye tanıyın. iOS eşleşme durumunu uygulamaya bildirmez; uygulama orada araca bir kez bağlandığını saklar ve kodu yeniden göstermez.
3. Bağlanın, servisleri bulun, MTU 247 isteyin.
4. Önce komut, sonra durum karakteristiğinin bildirimlerine abone olun.
5. El sıkışmayı yürütün.

Araç birden fazla cihaza aynı anda bağlanır: gerçek araçta saat bağlıyken telefondan kilit açıldı ve saat yeni durumu kendi bağlantısından gördü.

**Araç eşleşme kaydını silebilir.** Cihaz hâlâ eşleşmiş göründüğü için her deneme hemen kopar. iOS ve watchOS bunu `CBErrorDomain` 14 (`peerRemovedPairingInformation`) ile bildirir. Yeniden denemek işe yaramaz: cihazın Bluetooth ayarlarından aracı kaldırıp yeniden eşleştirin.

Bütün yazmalar cevaplı yazmadır (Write Request) ve komut karakteristiğine yapılır. ACK, mesajın geldiği karakteristiğe yazılır. Sertifikanın ilk bloğu 247 bayttır; ATT sınırını (244) aştığı için uzun yazma (Prepare/Execute) gerekir.

## Çerçeveler

İlk bayt mesaj numarasıdır. `0x10`–`0x1F` kısa mesaj (ILc), `0x21`–`0x2F` veri mesajıdır (HLc). Uzunluklar küçük-endian'dır.

### ILc: istek ve onay, 8 bayt

| Bayt | Alan |
|---|---|
| 0 | Mesaj numarası |
| 1 | Durum: `0` istek, `1` blok alındı, `2` mesaj tamamlandı |
| 2–3 | Onayda, alınan mesajın yük uzunluğu; istekte 0 |
| 4–7 | Akış alanı: uygulamanın `0x10` ve `0x13` isteklerinde 1, `0x11` isteğinde ve bütün onaylarında 0 |

### HLc: veri, 8 bayt başlık ve yük

Uygulamadan araca:

| Bayt | Alan |
|---|---|
| 0 | Mesaj numarası |
| 1 | Blok sırası (1'den başlar) |
| 2–3 | Bu bloktaki yük uzunluğu |
| 4–5 | Mesajın toplam uzunluğu |
| 6–7 | Toplam blok sayısı |

Bir blokta en çok `MTU - 8 = 239` bayt yük taşınır.

**Dikkat:** Araçtan gelen başlıkta 2–3 ile 4–5 alanlarının yer değiştirdiği düşünülüyor (**varsayım**). Gözlenen bütün araç mesajları tek blokluydu; tek blokta iki değer eşit olduğu için fark görünmez.

## Mesajlar

`‖` birleştirme demektir. İmzalar ECDSA P-256 / SHA-256, 64 bayt ham `r‖s` biçimindedir (DER değil). Açık anahtarlar 65 bayt `04‖X‖Y` biçimindedir.

| No | Yön | Uzunluk | Yük | İmzalanan bölge |
|---|---|---|---|---|
| `0x21` | uygulama → araç | 247 | Uygulama sertifikası ([ayrıntı](DIJITAL-ANAHTAR.md#sertifikalar)) | |
| `0x21` | araç → uygulama | 65 | Aracın açık anahtarı | |
| `0x22` | uygulama → araç | 74 | aracın sorusu (10) ‖ imza (64) | ilk 10 bayt |
| `0x22` | araç → uygulama | 80 | uygulamanın sorusu (10) ‖ sayaç (6) ‖ imza (64) | ilk 16 bayt |
| `0x23` | uygulama → araç | 82 | komut ve zaman (8) ‖ aracın sorusu (10) ‖ imza (64) | ilk 18 bayt |
| `0x26` | araç → uygulama | 85 | araç durumu (15) ‖ sayaç (6) ‖ imza (64) | ilk 21 bayt |
| `0x27` | iki yön | 10 | Rastgele soru (challenge) | |

İmzayı, açık kısmı uygulama sertifikasında bulunan anahtar atar: telefonda [sahiplik anahtarı](DIJITAL-ANAHTAR.md#telefondaki-iki-anahtar), saatte [saatin kendi anahtarı](DIJITAL-ANAHTAR.md#saat-anahtarı). İki anahtarla atılan imza da gerçek araçta kabul edildi.

## El sıkışma

```mermaid
sequenceDiagram
    participant U as Uygulama
    participant A as Araç
    A->>U: ILc 0x10 istek (sertifikanı gönder)
    U->>A: HLc 0x21 blok 1/2
    A->>U: ILc 0x10 durum 1
    U->>A: HLc 0x21 blok 2/2
    A->>U: ILc 0x10 durum 2
    U->>A: ILc 0x10 istek (anahtarını gönder)
    A->>U: HLc 0x21 aracın açık anahtarı
    U->>A: ILc 0x10 durum 2, uzunluk 65
    A->>U: HLc 0x27 aracın sorusu
    A->>U: ILc 0x11 istek (imzala)
    U->>A: HLc 0x22 imzalı yanıt
    A->>U: ILc 0x11 durum 2
    U->>A: HLc 0x27 uygulamanın sorusu
    U->>A: ILc 0x11 istek (imzala)
    A->>U: HLc 0x22 imzalı yanıt
    U->>A: ILc 0x11 durum 2, uzunluk 80
    A->>U: HLc 0x26 imzalı araç durumu
    U->>A: ILc 0x14 durum 2, uzunluk 85
```

- Sertifikayı araç istemeden göndermeyin. Her bloktan sonra aracın yanıtını bekleyin.
- Aracın açık anahtarını ilk bağlantıda öğrenip saklayabilirsiniz. Sonraki bağlantıda farklı bir anahtar gelirse bağlantıyı kesin.
- Aracın `0x22` imzasını ve içindeki sorunun sizin gönderdiğiniz soru olduğunu doğrulayın.
- `0x26` ancak imzası geçerliyse ve sayacı son kabul edilenden büyükse kabul edilir. Reddedilen mesaja onay yazmayın.

Bağlantı, en az bir `0x26` doğrulandığında komuta hazırdır. Saat uygulamaları ek olarak aracın `0x22` imzasını da şart koşar; kendi kodunuzda da öneririz. Araç bağlı kaldıkça yaklaşık 0,8 saniyede bir yeni durum yollar.

## Komut gönderme

```mermaid
sequenceDiagram
    participant U as Uygulama
    participant A as Araç
    U->>A: ILc 0x13 istek (komut izni)
    A->>U: HLc 0x27 yeni soru
    U->>A: HLc 0x23 imzalı komut
    A->>U: ILc 0x12 durum 2, uzunluk 82
```

| Komut | Bayt |
|---|---|
| Kilitle | `0x01` |
| Kilidi aç | `0x02` |
| Bagajı aç | `0x04` |
| Bagajı kapat | `0x05` |
| Çalıştır | `0x0E` |

Komut ve zaman alanı: komut (1) ‖ yıl (2, **büyük-endian**) ‖ ay ‖ gün ‖ saat ‖ dakika ‖ saniye. Zaman **UTC**'dir.

- Her komut yeni bir soru ister; eski soruyu yeniden kullanmayın.
- `0x12` onayı komutun alındığını gösterir, uygulandığını göstermez.
- Onay gelmezse sonuç belirsizdir. Komutu kendiliğinden yinelemeyin; kullanıcı araca bakıp karar versin.
- Aracı durduran bir komut bilinmiyor.

## Araç durumu

`0x26` içindeki 15 bayt sırasıyla: çalıştırılabilir, menzilde, kilit, sürücü kapısı, ön yolcu kapısı, arka sol kapı, arka sağ kapı, bagaj, dört cam (ön sol, ön sağ, arka sol, arka sağ), bagaj açılabilir, camlar kullanılabilir, araç durumu.

| Alan | Değer | |
|---|---|---|
| Kilit | 1 kilitli, 2 açık | Gözlendi |
| Bagaj | 0 kapalı, 1 açık | Gözlendi |
| Cam | 0 kapalı, 200 tam açık | Dört baytın da değiştiği gözlendi |
| Kapılar | 0 kapalı, 1 açık | Sürücü kapısında gözlendi, diğerleri **varsayım** |

Uygulama açık cam, kapı ve bagajı bu baytlardan gösterir ve bildirir. Cam yüzdesi değerin yarısıdır; sürücü kapısı dışındaki kapıların eşlemesi araçta gözlenmedi.

Diğer değerlerin anlamı bilinmiyor; önemli bir kararı bunlara bağlamayın. Komuttan sonra kilit yaklaşık 1,5 saniyede, bagajın kapanması 6 saniyede bu mesajda görünür.

<a id="uzaklaşınca-kilitle"></a>

## Otomatik kilit

Ayarlar > "Otomatik kilit". İki ayrı anahtar vardır, ikisi de varsayılan olarak kapalıdır: **Uzaklaşınca kilitle** ve **Yaklaşınca aç**. 28 Aralık 2026'da bir Android telefon ve tek araçta uygulama açıkken üç kez açtı, bir kez kilitledi. **Telefon cepteyken, arka planda ve iPhone'da denenmedi;** eşikler ve süreler tahmindir.

> **Bilinen zayıflık:** uzaklaşma kararı için sinyalin birkaç saniye düşmesi yeter. Telefonu cebe koymak ya da elle kapatmak da sinyali düşürebilir; kilitlediğiniz araç siz yanındayken yeniden açılabilir. "Yaklaşınca aç"ı bunu bilerek kullanın. Kararlar [walk_away_detector.dart](../lib/src/ble/walk_away_detector.dart) ve [approach_detector.dart](../lib/src/ble/approach_detector.dart) içindedir.

### Uzaklaşınca kilitle

Araç açık görünürken telefon saniyede bir sinyal gücünü okur ve son beş değerin ortancasına bakar:

- Önce telefonun yakında olduğu görülür; uzaktan açılan araç hemen kilitlenmez.
- Sinyal art arda üç ölçümde uzak eşiğinin altında ve yakındaki değerden en az 12 dB düşükse kilitleme komutu **bir kez** gönderilir (eşiği geçtikten sonra yaklaşık 3–5 sn). Düşüş 15 dB'yi geçmiş ve sürüyorsa iki ölçüm yeter.
- Kapı ya da bagaj açık görünüyorsa komut gönderilmez, bir kez uyarılır. 2 dakika içinde kapanırsa ve telefon hâlâ uzaktaysa o zaman bir kez kilitlenir.
- Komut gitmeden bağlantı zayıflarken koparsa 3 dakika boyunca yeniden aranır. Bulunursa ve araç hâlâ açık, kapılar kapalı, telefon yakın değilse kilit bir kez gönderilir; bulunamazsa uyarılır.
- Komuttan sonra 5 saniye içinde araç kilitli görünmezse ya da komut gönderilemezse bildirimle uyarılır.

### Yaklaşınca aç

Kilit açma komutu yalnızca şunların **hepsi** birlikteyken, **bir kez** gider:

1. İmzası doğrulanmış ve en çok 5 saniyelik araç durumu "kilitli" diyor.
2. Araç son kilitlendiğinden ya da kullanıldığından beri uzaklaşıldığı görülmüş: bağlantı sürerken üç ölçüm uzak eşiğinin altında; ya da bağlantı zayıflarken (veya uzaklaşınca kilitlemeden sonra) kopmuş ve en az 60 saniye dönmemiş. Güçlü sinyalde kopma sayılmaz. Uygulama yeniden başlayınca kanıt yoktur. Bağlantıyı uygulama bıraktıysa, araç en az 2 dakika beklenip görülmemiş olması da sayılır; o durumda sinyalin ayrıca yükselmesi aranır.
3. Ortanca sinyal art arda iki ölçümde yakın eşiğinde ve uzaktaki en düşük değerden en az 10 dB yüksek (60 saniyelik kopmadan sonraki yeni bağlantıda yükseliş aranmaz).
4. Başka bir komut yürümüyor, son otomatik açmadan en az 2 dakika geçmiş, kanıttan sonra elle komut verilmemiş, araç kilitleneli en az 20 saniye olmuş.
5. Telefon kilitli değil ya da "Telefon kilitliyken de aç" seçili. Kilit durumu öğrenilemezse kilitli sayılır.

Bu yüzden aracın yanında kilitlemek, gerçekten uzaklaşıp dönmeden kilidi açtırmaz.

"Kapı açılmazsa yeniden kilitle" (varsayılan açık): otomatik açmadan sonra 60 saniye içinde hiçbir kapı açılmaz ve araç hâlâ açık görünürse bir kez kilitlenir. Bağlantı bu sırada koparsa aracın açık kalmış olabileceği bildirilir. Üst üste iki otomatik açmada kapı hiç açılmazsa yaklaşınca açma, uygulama açılana ya da kullanıcı kendi komutunu verene kadar duraklar; araç eve yakınken gece boyunca açılıp kilitlenmesin.

### Eşikler

| Seçim | Yakın (açma) | Uzak |
|---|---|---|
| Yakın | −64 | −76 |
| Orta | −70 | −82 |
| Uzak | −76 | −88 |

Ayarsız durumda uzaklaşınca kilitlemenin kurulduğu yakınlık −72'dir. **Mesafeyi ayarla** kendi telefonunuzla iki ölçüm alır (aracın yanında ve 10–15 adım uzakta). Aradaki fark en az 14 dB olmalıdır; yakın eşiği = yanında − fark/3, uzak eşiği = uzakta + fark/4, aralarında en az 8 dB kalır. Ölçüm sürerken hiçbir otomatik komut gönderilmez.

### Arka planda bekleme

"Yaklaşınca aç" açıkken araç menzilden çıkınca telefon süresiz bir bağlantı isteğiyle bekler (Android `autoConnect`, iOS bekleyen bağlantı). Bu yalnız daha önce bağlanılan araç için yapılır; eşleştirme ya da anahtar kurulumu başlatmaz. Kilitli araca 90 saniye bağlı kalınır ve yaklaşılmıyorsa, aracı uyanık tutmamak için bağlantı bırakılır; 2 dakika, sonraki seferlerde 5 dakika sonra yeniden beklenir. Uygulamayı açmak, telefonun kilidini açmak ya da aracın gerçekten menzilden çıkması bu araları sıfırlar.

### Sınırlar ve riskler

- Sinyal mesafeyi kesin göstermez. Cep, çanta, vücut, duvar ve telefon modeli sonucu değiştirir.
- Hırsızlar özel cihazlarla sinyali uzaktan taşıyabilir. Telefonunuzu tutan kişi aracı açabilir. Araç eve yakın park edilmişse istemeden açılabilir. Pil tüketimi artar.
- Araç uykudayken Bluetooth'ta görünüp görünmediği bilinmiyor. Görünmüyorsa açılma ancak araç uyanınca olur.
- Bağlantı bırakıldıktan sonra dönerseniz açılma **birkaç dakika** gecikebilir; ekran kapalıyken Android zamanlayıcıları daha da geciktirebilir. Aracın yanında 90 saniyeden uzun kalıp sonra uzaklaşırsanız uzaklaşma görülmeyebilir ve kilit kendiliğinden açılmaz.
- Yeniden kilitleme kapı bilgisine dayanır; kapı alanlarının anlamı doğrulanmadı.
- Uygulama son uygulamalardan kaydırılıp kapatılırsa çalışmaz; Android'de "Otomatik kilit durdu, uygulamayı açın" bildirimi çıkar. Telefon yeniden başlayınca uygulamayı açmanız gerekir.
- Android'de "Otomatik kilit" bildirimi görünür; bağlantıyı ve beklemeyi bir ön plan servisi tutar. "Durdur" uygulama yeniden açılana kadar durdurur. Pil ayarı "Kısıtlanmamış" değilse telefon servisi durdurabilir.
- iPhone arka planda zamanlayıcıları durdurur; bırakma ve yeniden bekleme gecikebilir. Swift tarafı derlenip denenmedi.

### Gerçek araçta deneme

Aracı görebildiğiniz bir yerde, yanınızda anahtarla deneyin.

1. Uygulamayı açın, araca bir kez bağlanın, bildirim iznini verin ve telefonda pil kullanımını "Kısıtlanmamış" yapın.
2. Ayarlar > Otomatik kilit > "Mesafeyi ayarla": iki adımı telefonu cebinize koyarak yapın.
3. Yalnız "Uzaklaşınca kilitle"yi açın. Aracın kilidini açın, 10 saniye yanında durun, sonra uzaklaşın. Kaç adımda ve kaç saniyede kilitlendiğini not edin.
4. "Yaklaşınca aç"ı açın; önce "Yalnızca telefonun kilidi açıkken" seçin. Aracın yanında uygulamadan kilitleyin ve 1 dakika bekleyin: açılmamalı.
5. İyice uzaklaşın (en az 1 dakika), telefonun kilidini açıp geri dönün: açılmalı.
6. Kapıyı açmadan 70 saniye bekleyin: yeniden kilitlenmeli ve bildirim gelmeli.
7. "Telefon kilitliyken de aç"ı açın, telefon cebinizde ve ekran kapalıyken 5. adımı yineleyin.
8. 15 dakika ve birkaç saat uzak kalıp dönün; açılma gecikmesini not edin.
9. Aracın yakınında (evde) telefonu bırakıp aracın istemeden açılıp açılmadığına bakın.
10. Ayarlar > Teşhis günlüğünü açın, `OTOMATİK` satırlarına bakın: karar nedeni, ortancalar, eşikler (ayarlı/hazır), uzaklaşmadan bu yana süre ve "kilitlenmeden … sn sonra" ilk temas süresi. Aracın uykudayken görünüp görünmediği bu sürelerden anlaşılır.

## Örnek baytlar

Kendi kodunuzu bu değerlerle sınayabilirsiniz. Hepsi uydurmadır ve [doc_examples_test.dart](../test/docs/doc_examples_test.dart) tarafından uygulamanın kodundan doğrulanır.

| Ne | Baytlar |
|---|---|
| Komut izni isteği (`0x13`) | `13 00 00 00 01 00 00 00` |
| İmza isteği (`0x11`) | `11 00 00 00 00 00 00 00` |
| 85 baytlık durum için onay (`0x14`) | `14 02 55 00 00 00 00 00` |
| Sertifika, blok 1 başlığı | `21 01 ef 00 f7 00 02 00` |
| Sertifika, blok 2 başlığı | `21 02 08 00 f7 00 02 00` |
| Komut mesajı başlığı | `23 01 52 00 52 00 01 00` |
| Kilitle, 2 Ocak 2026 03:04:05 UTC | `01 07 ea 01 02 03 04 05` |

İmzalı tam mesaj örnekleri: [protocol_vectors.dart](../test/ble/support/protocol_vectors.dart) ve [messages_test.dart](../test/ble/messages_test.dart).

## Bilinmeyenler

- `0x24` (eşleşme silme) ve `0x25` (kalibrasyon) mesajlarının içeriği
- Araç durumundaki kapı alanlarının ve son üç baytın kesin anlamı
- Araçtan gelen çok bloklu mesajların başlık düzeni
- Sayacın araç yeniden başlayınca sıfırlanıp sıfırlanmadığı
