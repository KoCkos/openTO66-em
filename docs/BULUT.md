# Bulut servisleri

Uygulamanın sunucudan ne istediğini ve yanıtın hangi alanlarını okuduğunu anlatır. Adresler ve yollar bu repoda yoktur; aşağıdaki `paths` ve `hosts` adları [API dosyasındaki](API-DOSYASI.md) alanlardır. Kod: [lib/src/auth/](../lib/src/auth/) ve [lib/src/cloud/](../lib/src/cloud/).

Servisler resmi olarak belgelenmemiştir ve haber verilmeden değişebilir. Alanların hepsinin gelmeyebileceğini varsayın; bu kod eksik alanı "veri yok" sayar.

## Giriş

Standart OAuth 2.0 yetkilendirme kodu akışıdır. İstemci sırrı yoktur, PKCE (S256) kullanılır.

1. Rastgele `code_verifier`, `state` ve `nonce` üretin.
2. `authorizeEndpoint` adresini **sistem tarayıcısında** açın. (Bu uygulama yalnızca iOS 15.4 öncesinde kendi penceresini kullanır; nedeni [IOS.md](IOS.md#bilinmesi-gerekenler) içindedir.) Parametreler: `client_id`, `redirect_uri`, `response_type=code`, `scope`, `state`, `nonce`, `code_challenge`, `code_challenge_method=S256`.
3. Dönüşte `state` değerini karşılaştırın.
4. `tokenEndpoint` adresine form gövdesiyle POST gönderin: `grant_type=authorization_code`, `client_id`, `code`, `redirect_uri`, `code_verifier`.
5. Süre dolmadan yenileyin: `grant_type=refresh_token`, `client_id`, `refresh_token`.

Dikkat edilecekler:

- Aynı anda birden fazla yenileme isteği göndermeyin. Uygulama, ön plan ve arka plan için ortak bir kilit kullanır.
- Oturumu yalnızca sunucu `invalid_grant` derse kapatın. Ağ hatasında kapatmayın; dijital anahtar internetsiz de çalışmalıdır.
- Hesap kimliği, erişim belirtecindeki `sub` alanıdır.

## Ortak kurallar

Her REST isteğinde `Authorization: Bearer …`, `Accept: application/json`, `Accept-Language: tr` ve API dosyasındaki `headers` gönderilir.

| Yanıt | Anlamı |
|---|---|
| 401 | Oturum geçersiz |
| 403 | İzin yok. Bu kod REST'te 403'ü de oturum reddi sayar, klimada ayrı gösterir |
| 204 veya boş gövde | Kayıt yok |

## Araçlar ve durum

| `paths` | Sunucu | İstek | Ne verir |
|---|---|---|---|
| `vehicleList` | araç | GET | `ownedVins`, `friendVins` |
| `vehicleInfo` | araç | GET, `vin` | Telemetri |
| `configuration` | araç | GET, `vin` | Birim tercihleri |
| `navVehicles` | navigasyon | GET | Ad, model, batarya kapasitesi |
| `otaUpdate` | araç | GET | Bekleyen yazılım güncellemeleri |

Araç kaydındaki alanlar: `vinNumber`, `plateNumber`, `name`, `manufacture`, `model`, `year`. Navigasyon kaydı plakayla eşleştirilir.

`vehicleInfo` yanıtında, `telemetry` altında okunan alanlar:

| Bilgi | Yol | Birim |
|---|---|---|
| Batarya | `battery.content.batteryStateOfCharge.batteryStateOfChargeValue` | % |
| Batarya enerjisi | `battery.content.batteryTotalEnergy.batteryTotalEnergyValue` | kWh |
| Batarya sıcaklığı | `battery.content.temperature` | °C. Bazı araçlarda hep 0 geliyor; uygulama 0'ı boş sayar ve göstermez |
| 12 V batarya | `batteryPowerStatus.batteryPowerStatusContent.lowVoltageStateOfChargeValue.lowVoltageStateOfChargeValue` | % |
| Menzil | `vehicleRange.content.estRange.range` | km |
| Toplam mesafe | `odometerStatus.odometerStatusContent.odometer.odometerValue` | **metre** |
| Dış sıcaklık | `odometerStatus.odometerStatusContent.outsideTemp.outsideTempValue` | °C |
| İç sıcaklık | `odometerStatus.odometerStatusContent.insideTemp.insideTempValue` | °C |
| Lastik basıncı | `tirePressure.content.frontLeft.frontLeftValue` (diğer köşeler aynı düzende) | kPa |
| Lastik sıcaklığı | `tireTemperature.tireTemperatureContent.frontLeftTireTemp.frontLeftTireTempValue` | °C |
| Konum | `location.content.latitude.latitudeValue`, `location.content.longitude.longitudeValue` | derece |
| Sürüş modu | `driveMode.content.driveModeState.driveMode` | `DRIVEMODE_…` |
| Şarj durumu | `obcState.content.chargeMode.chargeModeEnumValue` | `CHRGMODE_…` |
| Araç durumu | `vehicleStatus.content.vehicleStat.vehicleStatusValueEnum` | `VehStat_…` |
| Son veri zamanı | `updatedOn` | tarih |

Sabit değerlerin Türkçe karşılıkları [unit_convert.dart](../lib/src/cloud/unit_convert.dart) içindedir.

**Veri eski olabilir.** Araç derin uykuya geçince veri göndermeyi bırakır; sunucu son bilinen değeri döndürür. Ekranda her zaman `updatedOn` zamanını gösterin.

### Şarj

Sunucu şarj gücünü, kalan süreyi, şarj türünü ve hedefi vermez. Uygulama bunları art arda gelen batarya enerjisi ve yüzdesinden tahmin eder: [charge_estimator.dart](../lib/src/charging/charge_estimator.dart).

## Klima

REST değil, gRPC'dir (HTTP/2). Sunucu `hosts.climate` ve `hosts.climatePort`, yollar `climateStatus` ve `climateCommand` alanlarındadır.

```proto
syntax = "proto3";

message GetClimateControlRequest { string vin = 1; }
message ClimateControlCommandRequest { string vin = 1; HvacInfo hvac = 2; }
message ClimateControlStatusResponse { HvacInfo hvac = 1; }
message HvacInfo { bool activate = 1; Temperature mainTemperature = 2; }
message Temperature { float value = 1; }
```

- Durum çağrısı akış döndürür; ilk mesaj yeterlidir.
- Uygulama 16–30 °C dışında bir sıcaklık göndermez.
- Belirteç `authorization` başlığında gider. gRPC 16 oturum, 7 izin hatasıdır.
- Komut yanıtı da akıştır. Uygulama akışı sonuna kadar (en çok 75 sn) okur; her mesajın 2. alanını durum dizgesi (`PENDING`, `COMPLETED`, `FAILED` …) sayar. Bu şema **doğrulanmadı**; düzgün biten akışta tanınmayan yanıt başarı sayılır. `COMPLETED` ya da `FAILED` okunmadan akış sıfırlanır, kapanır, süresi dolar, gRPC 2, 4 veya 14 (ya da HTTP 502, 503, 504) ile biterse ya da okunan son durum `PENDING`, `TIMEOUT` veya `CANCELLED` kalırsa sonuç "araçtan yanıt yok" sayılır.
- Komutun kabul edilmesi klimanın çalıştığını göstermez; sonucu durum çağrısıyla doğrulayın.
- Akıllı saat bu servise bağlanmaz. Saatten gelen klima isteğini telefon gönderir ve sonucu saate bildirir: [SAAT.md](SAAT.md#mesajlar).

`TESTVIN0000000001` için 22 °C'de açma komutu, 5 baytlık gRPC çerçevesiyle:

```text
00 00 00 00 1e
0a 11 54 45 53 54 56 49 4e 30 30 30 30 30 30 30 30 30 31
12 09 08 01 12 05 0d 00 00 b0 41
```

### Uykudaki araçta klima komutu

Gözlem (**tek bir araçta, Android'de, bir kez**): araç derin uykudayken sunucu komutu kabul etti, akışı yaklaşık 60 saniye açık tuttu ve sonuç vermeden sıfırladı (HTTP/2 `RST_STREAM`). Yaklaşık 40 saniye sonra gönderilen aynı komut 1,5 saniyede `COMPLETED` döndü. İlk komut aracı uyandırmış görünüyor; bu kesin değildir.

Uygulama bunun için tek dokunuşta şöyle davranır. Bu akış 28 Aralık 2026'da bir Android telefon ve tek araçta denendi: klima 3. gönderimde, 72 saniyede açıldı.

**Uygulamayı açık tutun.** Aynı denemede uygulama arka plana geçtikten yaklaşık 5 saniye sonra bağlantı iki kez koptu; nedeni büyük olasılıkla Android'in arka plandaki ağ kısıtlamasıdır.

1. Komut gider. Sonuç 8 saniyede gelmezse ya da araç verisi derin uykuyu veya 10 dakikadan eski bir zamanı gösteriyorsa "Araç uyandırılıyor…" yazılır. Bu tahmin yalnızca yazıyı etkiler.
2. Yanıt beklenirken klima durumu 15 saniyede bir okunur; klima açılmışsa yeni komut gitmez. Yanıt gelmez ve istenen durum görünmezse 5 saniye sonra aynı komut yeni bağlantıyla gönderilir. Denemeler sonuçsuz biterse ya da durdurulursa durum 5 dakika daha okunur.
3. Bir dokunuşta en çok 3 gönderim yapılır; dokunuştan 4 dakika sonra yenisi başlatılmaz. Kullanıcı düğmeye basıp denemeyi durdurabilir; gönderilmiş komut yine de uygulanabilir. İki komut aynı anda gitmez.
4. `FAILED`: son 10 dakikada yanıt alınmış başka bir klima komutu varsa yinelenmez. Yoksa ve uyandırma sürüyorsa yalnızca bir kez yinelenir.
5. İnternet, oturum ve izin hataları yinelenmez. Tek istisna: daha önce bir komut gitmişken sonraki denemede bağlantı kurulamaması.

### Klima süresi ve zamanlama

Uzaktan açılan klima **15 dakika sonra kendiliğinden kapanır.** Komutta süre alanı yoktur (yalnızca araç, aç/kapat, sıcaklık) ve "kapat" hiç göndermeyen bağımsız bir projede de aynı 15 dakika görülüyor. Sayacı sunucu mu araç mı tutuyor, **bilinmiyor**. Açıkken yeniden "aç" göndermenin süreyi uzatıp uzatmadığı da **bilinmiyor**; uygulama buna güvenmez.

15 dakikadan uzun süre seçilirse uygulama klimanın kapandığını görünce yeniden açar. **Bu özellik araçta denenmedi**, yalnızca sahte araçla test edildi. Arka planda ağ kısıtlaması ([yukarıda](#uykudaki-araçta-klima-komutu)) bunu da etkileyebilir.

| Konu | Kural |
|---|---|
| Bakışlar | Kabul edilen komuttan 5, yaklaşık 14 ve 15,5 dakika sonra; hâlâ açık ya da okunamıyorsa 10 dakika boyunca 2, sonra 5 dakikada bir |
| Süre değişikliği | Klima açıkken seçilen süre o andan başlar; 15 dakika seçilirse sürdürme biter |
| Yeniden açma | Durum "kapalı" ve son komuttan en az 15,5 dakika geçmişse; süre dolmasına 2 dakikadan az kaldıysa açılmaz |
| Elle kapatma | Klima açık görüldükten sonra 15 dakikası dolmadan kapalı okunursa oturum biter, geri açılmaz |
| Süre sonu | Klima açıksa "kapat" gönderilir; "Ben kapatana kadar" en çok 6 saat sürer |
| Sonuçsuz komut | Bir turda en çok 3 gönderim (4 dakika); en çok 3 tur, 3 dakika arayla |
| Durdurma | Batarya %20 altında ve şarj olmuyorsa; taze veride araç sürüşteyse (planın ilk açılışında "açık" ya da "hazır" da durdurur; sonrasında bunun nedeni klimanın kendisi olabilir). Özet okunamazsa engellenmez |
| Gecikme | Saati 10 dakikadan fazla geçen plan çalışmaz; bakışı 20 dakikadan fazla geciken oturum bırakılır |
| Kullanıcı | Klimayı kapatmak, çıkış, araç değişimi ya da API dosyasını kaldırmak oturumu komuttan önce bitirir |

Sınırlar: kapanma ile yeniden açma arasında klima 1-3 dakika (araç durumu geç bildirirse daha uzun) kapalı kalabilir. Süre içinde klima araçtan ya da başka bir uygulamadan, 15 dakikalık kapanmadan hemen önce (son bir buçuk dakikada) ya da daha açık olduğu hiç görülmeden kapatılırsa bu, aracın kendi kapatmasından **ayırt edilemez** ve yeniden açılır; kalıcı olarak durdurmak için bu uygulamadan "Sürdürmeyi bırak" ya da "Klimayı kapat" kullanılır.

Android'de her iş için kesin alarm kurulur (`android_alarm_manager_plus`); alarm uygulama kapalıyken de çalışır, aynı tur WorkManager işi olarak da sıraya konur. iOS arka planda zamanla komut göndermeye izin vermez: yalnızca hatırlatma gelir, oturum ve planlar uygulama açıkken yürür.

Aracın kendi ekranındaki klima zamanlaması telefon olmadan çalışır.

### Aracı uyandırma

Derin uykudaki araçtan veri istemek için bilinen bir çağrı yoktur. Kapalı klimaya "kapat" komutu göndermek araçta denendi ve işe yaramadı.

## Sürüş günlüğü

Yalnızca okunur, araç sunucusundadır.

| Ne | Yol | Sorgu |
|---|---|---|
| Haftalık | `driveBase`/{şasi no}/`driveWeekly` | `anchor_date=YYYY-MM-DD`, `limit`, `offset` |
| Aylık | `driveBase`/{şasi no}/`driveMonthly` | `anchor_month=YYYY-MM`, `limit`, `offset` |
| Yıllık | `driveBase`/{şasi no}/`driveAnnual` | `anchor_year=YYYY`, `limit`, `offset` |
| Tek yolculuk | `driveBase`/{şasi no}/`driveJourneys`/{yolculuk kimliği} | |

- `limit` için 200 çalışır, 500 reddedilir.
- `journeys_pagination.has_more` doğru olduğu sürece `offset` değerini artırarak devam edin.
- Dönem yanıtı: `summary` (toplam km, süre, hız, puan), `period_km` (grafik) ve `journeys`.
- Yolculuk kaydı: `journey_id`, `start_ts`, `end_ts`, `total_distance_km`, `total_kwh_consumed`, `duration_min`, `avg_speed_kmh`, `avg_kwh_per_100km`, `end_soc_pct`, `journey_score`, `start_location`, `end_location`.
- Yolculuk kimliği şasi numarası içerebilir; ekranda ve kayıtlarda göstermeyin.

Dönem yanıtından toplam enerji okunmaz; uygulama `total_km` × `avg_kwh_per_100km` / 100 ile hesaplar (yüklenen yolculuk listesi eksik olabilir). Maliyet, girilen tek bir ₺/kWh fiyatıyla telefonda hesaplanır: [drive_cost.dart](../lib/src/ui/drive_cost.dart).

Bütün alanlar: [drive_models.dart](../lib/src/cloud/drive_models.dart). `navJourneys` ise navigasyon sunucusundaki eski rota kayıtlarıdır ve bütün sürüşleri içermez.

### Sürüş içgörüleri

`driveBase`/{şasi no}/`driveInsights`, araç sunucusu, GET. Okunan alanlar:

- `this_month`, `last_month` (veya `last_month_calendar`), `all_time`: dönem özetleri (mesafe, süre, tüketim, puan)
- `comparison`: geçen aya göre `higher`, `lower` veya `equal`
- `community_comparison`: `you` ve `community` ortalamaları
- `last_charge`: enerji, `total_price`, `currency`, `charge_type`
- `last_journey`: mesafe, süre, il ve ilçe

Koordinatlar ve kayıt kimlikleri modele alınmaz. Kod: [drive_insights.dart](../lib/src/cloud/drive_insights.dart)

## Servis durumu

`serviceCards`/{şasi no}, araç sunucusu, GET. `datas` listesindeki her iş emrinde okunan alanlar: `processType`, `currentStatus` ve `status`, `lastUpdatedDate`, `offeredRequests` (açıklama ve `isCompleted`), `offeredRequestProgress` (`completedOfferedReqCount`, `totalOfferedReqCount`). Kod: [service_cards.dart](../lib/src/cloud/service_cards.dart)

## Destek kayıtları

`supportTickets`, destek sunucusu (`hosts.support`), GET. Hesaba bağlıdır, araç seçimi gerekmez. Okunan alanlar: `ticketStatus`, `ticketType`, `category`, `subCategory`, `priorityLevel`, `description`, `createDate`, `endDate`. Kayıt kimlikleri gösterilmez. Kod: [support_tickets.dart](../lib/src/cloud/support_tickets.dart)

## Araca rota gönderme

`route` yolu, navigasyon sunucusu. GET kayıtlı rotayı verir, POST yenisini kaydeder.

```json
{
  "source": "API dosyasındaki route.source",
  "startingPoint": { "placeName": "…", "geolocation": { "latitude": 0, "longitude": 0 } },
  "arrivalPoint": { "placeName": "…", "geolocation": { "latitude": 0, "longitude": 0 }, "address": { "city": "…" } },
  "waypoints": []
}
```

`address` alanları: `countryCode`, `countryName`, `county`, `city`, `district`, `subDistrict`, `street`, `block`, `postalCode`, `houseNumber`. Bilinmeyen alanlar, hiçbiri bilinmiyorsa `address` da yazılmaz. Bu kod başlangıç ve varış noktasını zorunlu tutar; başlangıç aracın son konumudur.

Gönderdikten sonra GET ile kaydı okuyup hedefin değiştiğini doğrulayın. Gövde biçimi incelemeden çıkarıldı; sunucunun hangi alanları zorunlu tuttuğu bilinmiyor.

### Harita bağlantısından konum

Google Haritalar'ın telefondan paylaştığı bağlantılar **koordinat içermez**; yalnızca yer adı ve `ftid` yer kimliği bulunur. İzlenen yol:

1. Paylaşılan metindeki ilk harita bağlantısı alınır, kısa bağlantı yönlendirme izlenerek açılır.
2. Bağlantıda koordinat varsa kullanılır.
3. Yoksa yer adı telefonun adres bulucusunda aranır (Android `Geocoder`, iOS `CLGeocoder`). API anahtarı gerekmez.
4. Yer kimliğinin ilk yarısı bir S2 hücresidir ve yaklaşık konumu verir. Ölçülen sapma 2,5 km'ye kadar çıktığı için hedef olarak kullanılmaz; sonuçların en yakınını seçmeye ve 15 km'den uzak olanı reddetmeye yarar.
5. Yer kimliği yoksa bulunan yer kesin sayılmaz ve kullanıcı onaylamadan gönderilmez.

Kod: [route_service.dart](../lib/src/cloud/route_service.dart), [place_hint.dart](../lib/src/cloud/place_hint.dart), [route_send.dart](../lib/src/ui/route_send.dart). iOS'ta paylaş menüsü yoktur; bunun için ayrı bir paylaşma uzantısı gerekir.

## Dijital anahtar çağrıları

[DIJITAL-ANAHTAR.md](DIJITAL-ANAHTAR.md#sunucu-çağrıları)
