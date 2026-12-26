# Kendi aracınızın görselini kullanmak

Uygulamadaki SUV ve sedan geçici çizimlerdir. Bu rehber, yerlerine kendi aracınızın fotoğrafını veya hareketli karelerini nasıl koyacağınızı anlatır.

| Ne istiyorsunuz | Ne gerekir | Bölüm |
|---|---|---|
| Çizimin rengini veya biçimini değiştirmek | Yalnızca kod | [Çizimi değiştirmek](#çizimi-değiştirmek) |
| Kendi fotoğrafım görünsün | Araç başına bir görsel | [Fotoğraf koymak](#fotoğraf-koymak) |
| Bagaj, kapı, şarj hareket etsin | Hareket başına 6–12 kare | [Hareket eklemek](#hareket-eklemek) |
| Kodla uğraşmak istemiyorum | Görseller ve kod yazabilen bir yapay zekâ | [Yapay zekâya yaptırmak](#yapay-zekâya-yaptırmak) |

## Görsel nerelerde kullanılır

| Yer | Dosya | Boyut |
|---|---|---|
| Telefon ekranları | Kodla çizilir: [car_painter.dart](../lib/src/widgets/car_painter.dart), sahne: [car_stage.dart](../lib/src/widgets/car_stage.dart) | |
| Telefonun ana ekran widget'ı | `assets/cars/suv_gri.png` | 800×424 |
| Apple Watch | `ios/OpenTo66Watch/App/Assets.xcassets/Cars/suv_gri.imageset/suv_gri.png` | 264×120 |
| Wear OS | `wear/app/src/main/res/drawable-nodpi/car_suv_gri.png` | 420×191 |

Dosya adı `gövde_renk` biçimindedir. Boyutlar tam olmak zorunda değildir, ama oranı koruyun; büyük dosya uygulamayı şişirir ve saati yavaşlatır.

| Gövde | Renkler |
|---|---|
| `suv` | `gri` `siyah` `beyaz` `lacivert` `kirmizi` `yesil` `bej` |
| `sedan` | `gri` `siyah` `beyaz` `lacivert` `mavi` `yesil` `adacayi` |

En kolayı, aracınıza en yakın gövde ve rengin dosyasını değiştirmektir. Uygulamada **Araç görünümü**'nden o rengi seçersiniz; başka kod gerekmez.

## Görsel hazırlamak

- Aracı yandan veya hafif önden, bütünüyle kadrajda çekin. Gölgede veya bulutlu havada yansıma az olur.
- Arka planı silin ve **saydam PNG** olarak kaydedin.
- **Plakayı silin veya bulanıklaştırın.** Değiştirdiğiniz kodu herkese açık bir forka koyarsanız görsel de herkese açılır.
- Yalnızca kendi çektiğiniz veya kullanma hakkınız olan görselleri kullanın. Üreticinin resmi görsellerini bu repoya göndermeyin; böyle bir katkı kabul edilmez.

Aşağıdaki betik, saydam bir görselden bütün boyutları üretip doğru yerlere yazar. [Python](https://www.python.org/downloads/) ve `pip install pillow` gerekir. Repo klasöründe `gorsel_hazirla.py` adıyla kaydedin:

```python
import sys
from PIL import Image

kaynak, ad = sys.argv[1], sys.argv[2]  # aracim.png suv_gri
arac = Image.open(kaynak).convert("RGBA")
arac = arac.crop(arac.getchannel("A").getbbox())  # boş kenarları at

for yol, en, boy, doluluk in [
    (f"assets/cars/{ad}.png", 800, 424, 0.88),
    (f"ios/OpenTo66Watch/App/Assets.xcassets/Cars/{ad}.imageset/{ad}.png", 264, 120, 1),
    (f"wear/app/src/main/res/drawable-nodpi/car_{ad}.png", 420, 191, 1),
]:
    oran = min(en * doluluk / arac.width, boy * doluluk / arac.height)
    kucuk = arac.resize((round(arac.width * oran), round(arac.height * oran)), Image.LANCZOS)
    tuval = Image.new("RGBA", (en, boy))
    tuval.paste(kucuk, ((en - kucuk.width) // 2, (boy - kucuk.height) // 2))
    tuval.save(yol, optimize=True)
    print(yol)
```

```bash
python gorsel_hazirla.py aracim.png suv_gri
```

Bu adımdan sonra widget ve saatler kendi aracınızı gösterir. Telefon ekranları için aşağıdaki kod değişikliği de gerekir.

`flutter test tool/render_cars_test.dart` komutunu artık çalıştırmayın: bütün görselleri çizimden yeniden üretir ve sizinkilerin üstüne yazar.

## Fotoğraf koymak

Telefon ekranları aracı kodla çizdiği için sahnenin görsel okumasını sağlamak gerekir. Bu değişiklik hem fotoğraf hem hareketli kareler için yeterlidir.

**1.** `lib/src/widgets/car_frames.dart` dosyasını oluşturun:

```dart
/// Araç fotoğrafı ve hareket kareleri.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../ui/appearance/car_catalog.dart';

/// Hareketler ve kare sayıları. Kareniz yoksa sayıyı 0 bırakın; o harekette
/// duran görsel gösterilir. Aynı anda iki hareket varsa üstteki çizilir.
enum CarMotion {
  bagaj(0),
  sarj(0),
  kapi(0),
  far(0);

  const CarMotion(this.frames);
  final int frames;
}

/// Duran görsel (`assets/cars/suv_gri.png`) veya hareketin [i]. karesi
/// (`assets/car_frames/suv_gri/bagaj_01.webp`).
String carFramePath(CarModel m, CarColorSpec c, CarMotion motion, int i) =>
    i <= 0
    ? carAssetPath(m, c)
    : 'assets/car_frames/${m.id}_${c.id}/'
          '${motion.name}_${'$i'.padLeft(2, '0')}.webp';

class CarFrames extends StatefulWidget {
  const CarFrames({
    super.key,
    required this.model,
    required this.color,
    required this.progress,
  });

  final CarModel model;
  final CarColorSpec color;

  /// Her hareketin ilerlemesi: 0 kapalı, 1 açık.
  final Map<CarMotion, double> progress;

  @override
  State<CarFrames> createState() => _CarFramesState();
}

class _CarFramesState extends State<CarFrames> {
  String? _loaded;

  @override
  Widget build(BuildContext context) {
    var motion = CarMotion.bagaj;
    var frame = 0;
    for (final m in CarMotion.values) {
      final i = ((widget.progress[m] ?? 0) * m.frames).round();
      if (i > 0) {
        (motion, frame) = (m, i);
        break;
      }
    }
    if (frame > 0) _preload(motion);
    return Image.asset(
      carFramePath(widget.model, widget.color, motion, frame),
      fit: BoxFit.contain,
      gaplessPlayback: true,
      excludeFromSemantics: true,
    );
  }

  /// Hareket başlarken kalan kareleri önden okur; ilk oynatış takılmaz.
  void _preload(CarMotion motion) {
    final id = '${widget.model.id}_${widget.color.id}_${motion.name}';
    if (_loaded == id) return;
    _loaded = id;
    for (var i = 1; i <= motion.frames; i++) {
      final path = carFramePath(widget.model, widget.color, motion, i);
      unawaited(precacheImage(AssetImage(path), context));
    }
  }
}
```

**2.** [car_stage.dart](../lib/src/widgets/car_stage.dart) içinde `return CustomPaint(` ile başlayan bölümü (kapanan `);` dahil) bununla değiştirin:

```dart
return SizedBox(
  key: const Key('car_stage_canvas'),
  width: w,
  height: h,
  child: CarFrames(
    model: widget.model,
    color: widget.color,
    progress: {
      CarMotion.bagaj: _trunk.value,
      CarMotion.sarj: _charge.value,
      CarMotion.kapi: _doors.value,
      CarMotion.far: math.max(flash, _light.value),
    },
  ),
);
```

**3.** Aynı dosyada `import 'car_frames.dart';` satırını ekleyin; artık kullanılmayan `final t = context.tokens;` satırını ve `app_theme.dart` içe aktarımını silin. `car_painter.dart` kalmalıdır, sahnenin oranı oradan okunur.

**4.** Deneyin:

```bash
dart format lib
flutter analyze
flutter test test/ui/car_stage_test.dart
flutter run
```

Fotoğraflar bu kadardır: kare sayıları 0 olduğu için araç hareketsiz durur.

## Hareket eklemek

Sahne, aracın durumuna göre dört hareketi 0'dan 1'e oynatır. Siz her hareket için kapalıdan açığa giden kareleri verirsiniz; kapanırken aynı kareler tersten oynar.

| Ad | Ne zaman | Süre | Önerilen kare |
|---|---|---|---|
| `bagaj` | Bagaj açılınca | 0,9 sn | 10–12 |
| `sarj` | Şarj başlayınca | 1,1 sn | 8–12 |
| `kapi` | Kilit açılınca | 0,7 sn | 6–8 |
| `far` | Araç çalışınca; kilitlenip açılınca iki kez yanıp söner | 0,4 sn | 1–4 |

Süreler `car_stage.dart` içindeki `_controller(900)` gibi satırlardadır (milisaniye).

**1. Kareleri çekin.** Telefonu üç ayağa koyup hareketi videoya alın; telefon ve ışık kıpırdamamalıdır. Videodan kare çıkarmak için ([ffmpeg](https://ffmpeg.org/download.html)):

```bash
ffmpeg -i bagaj.mp4 -vf "fps=12,scale=960:-2" bagaj_%02d.png
```

Fazla kareleri silip kalanları 01'den başlayarak yeniden numaralayın. Sonuncusu tam açık hâl olmalıdır.

**2. Arka planı silin.** Bütün kareler **aynı boyutta ve aracın yeri aynı** kalmalıdır; kareleri tek tek kırpmayın, yoksa araç oynarken zıplar. Duran görsel de (`assets/cars/suv_gri.png`) aynı kadrajdan üretilmelidir. Yukarıdaki betik kenarları kırptığı için hareket kullanıyorsanız bu dosyayı kapalı kareden 960 piksel genişlikte kendiniz kaydedin.

**3. WebP olarak kaydedin** ve şu düzende yerleştirin:

```text
assets/car_frames/suv_gri/bagaj_01.webp   en az açık
assets/car_frames/suv_gri/bagaj_02.webp
...
assets/car_frames/suv_gri/bagaj_12.webp   tam açık
assets/car_frames/suv_gri/far_01.webp     farlar yanık
```

**4. Klasörü bildirin.** Flutter alt klasörleri kendisi taramaz; her gövde ve renk için `pubspec.yaml` içine bir satır ekleyin:

```yaml
  assets:
    - assets/cars/
    - assets/car_frames/suv_gri/
```

**5. Kare sayılarını yazın.** `car_frames.dart` içinde, örneğin `bagaj(12)` ve `far(1)`. Sayılar bütün renkler için ortaktır; bir renkte eksik kare varsa o anda görsel kaybolur.

Aynı anda iki hareket varsa (bagaj açıkken şarj) `CarMotion` listesinde üstte olan çizilir. Her kareyi 100 KB'ın altında tutun: 40 kare yaklaşık 4 MB ekler.

## Yeni renk veya gövde eklemek

Yeni bir ad eklemek için aynı adı dört yere yazın. Biri eksik kalırsa saat varsayılan `suv_gri` aracını gösterir:

1. [car_catalog.dart](../lib/src/ui/appearance/car_catalog.dart): `_suvColors` veya `_sedanColors` listesine `CarColorSpec('turuncu', 'Turuncu', Color(0xFFD9692B))`
2. [CarArt.swift](../ios/OpenTo66Watch/Core/Sources/OpenTo66WatchCore/Presentation/CarArt.swift): `known` listesine `"suv_turuncu"`
3. [CarArt.kt](../wear/core/src/main/kotlin/dev/opento66/wear/core/presentation/CarArt.kt): `known` listesine `"suv_turuncu"`
4. Görseller: yukarıdaki üç konum. Apple Watch klasörüne başka bir rengin `Contents.json` dosyasını kopyalayıp içindeki dosya adını değiştirin

Renk ve gövde adlarında yalnızca küçük harf ve rakam kullanın; Türkçe harf ve boşluk Android'de derlenmez.

## Çizimi değiştirmek

Fotoğraf istemiyorsanız çizimin kendisini değiştirebilirsiniz. Renkler `car_catalog.dart` içindeki `Color(...)` değerleridir, gövde çizgileri `car_painter.dart` içindedir. Sonra widget ve saat görsellerini yenileyin:

```bash
flutter test tool/render_cars_test.dart
```

## Ekran görüntüsü testleri

Görsel değişince Windows'taki ekran görüntüsü testleri eski görselle uyuşmaz. Yenilemek için:

```bash
flutter test --update-goldens test/ui/screenshot_test.dart
```

Bu komut README'deki görseli de yeniler. GitHub'daki testler ekran görüntülerini karşılaştırmaz.

## Yapay zekâya yaptırmak

Repo klasöründe dosya okuyup yazabilen bir kodlama asistanı kullanın. Görsellerinizi repo klasörünün içinde `gorsellerim` adlı bir klasöre koyun, parantezli yerleri doldurup şu metni verin:

```text
Bu repo openTO66 adlı Flutter uygulaması. Uygulamadaki geçici araç çizimlerinin
yerine benim görsellerimi koymanı istiyorum.

Gövde ve renk: [suv_gri]
Görsellerim: gorsellerim/ klasöründe. [Tek bir saydam PNG var. / Duran görsel ile
bagaj, sarj, kapi ve far hareketlerinin kareleri var.]

Önce docs/ARAC-GORSELI.md dosyasını baştan sona oku ve oradaki yolu izle.

1. Görsellere bak. Arka plan saydam mı, plaka görünüyor mu, hareket kareleri aynı
   boyutta ve hizada mı? Sorun varsa kod yazmadan önce bana söyle.
2. Üç boyutu üret ve yerlerine yaz: telefon widget'ı, Apple Watch, Wear OS.
3. lib/src/widgets/car_frames.dart dosyasını belgedeki gibi oluştur ve
   car_stage.dart içindeki çizimi onunla değiştir. CarStageState içindeki
   animasyon denetleyicilerine, süreye ve erişilebilirlik etiketine dokunma.
4. Kare varsa assets/car_frames/ altına koy, pubspec.yaml'a klasörü ekle ve
   CarMotion içindeki sayıları gerçek kare sayılarıyla doldur.
5. tool/render_cars_test.dart dosyasını çalıştırma; görsellerimi siler.
6. dart format, flutter analyze ve "flutter test -x screenshot" çalıştır. Hepsi
   geçene kadar düzelt; testleri silerek veya gevşeterek geçirme.
7. Uygulamayı açabiliyorsan ana ekranın görüntüsünü al, araç kesilmiş mi, çok
   küçük mü, koyu temada kayboluyor mu kontrol et.

Görsellerde veya kodda başka bir şeyi değiştirme. Commit ve push yapma. Bitince
değişen dosyaları ve denemediğin şeyleri yaz.
```

Aracın çevresinde parmakla döndürme gibi daha fazlasını istiyorsanız, aracın çevresinde eşit aralıklarla çekilmiş 24 veya daha fazla kare hazırlayın ve bunu metne ayrıca ekleyin; belgedeki kod yalnızca sabit açıyı destekler.
