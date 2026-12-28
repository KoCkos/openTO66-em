/// Teşhis günlüğü: kullanıcının geliştiriciye gönderebileceği olay akışı.
///
/// GÜVENLİK KURALI: bu günlük herkese açık paylaşılabilir. İki katman vardır:
///  1. Çağıran yalnızca sabit metin, enum adı, sayısal kod ve hata TÜRÜ yazar;
///     sunucu yanıtı, API dosyası, adres, kimlik veya ad yazmaz.
///  2. Her satır yazılmadan önce [sanitizeDiagText] süzgecinden geçer.
/// Süzgeç kişi adlarını tanıyamaz (yalnız `ad: …` gibi etiketliyse); bu yüzden
/// birinci katman esastır.
library;

import 'dart:async';
import 'dart:io';

import '../core/mask.dart';

/// Uygulama sürümü; `pubspec.yaml` ile eşitliği testle denetlenir.
const String kDiagAppVersion = '0.1.0+1';

/// Halka tampon: en çok [capacity] satır tutar; [attach] sonrası diske de yazar.
class DiagLog {
  DiagLog({this.capacity = 500, this._clock = DateTime.now});

  static final DiagLog instance = DiagLog();

  final int capacity;
  final DateTime Function() _clock;
  final List<String> _lines = <String>[];
  File? _file;
  bool _dirty = false;
  Future<void> _io = Future<void>.value();

  List<String> get lines => List<String>.unmodifiable(_lines);

  /// Bir olay ekler. Asla hata fırlatmaz.
  void add(String tag, String message) {
    _lines.add('${_stamp(_clock())} [$tag] ${sanitizeDiagText(message)}');
    _trim();
    _save();
  }

  /// Kalıcı dosyayı bağlar; önceki oturumun satırları başa eklenir.
  Future<void> attach(Directory dir) async {
    try {
      await dir.create(recursive: true);
      final file = File('${dir.path}/diag.log');
      if (await file.exists()) {
        final old = (await file.readAsString())
            .split('\n')
            .where((l) => l.isNotEmpty);
        _lines.insertAll(0, old);
        _trim();
      }
      _file = file;
      _save();
    } on Object {
      // Dosya okunamıyorsa günlük yalnız bellekte tutulur.
    }
  }

  Future<void> clear() {
    _lines.clear();
    _save();
    return flush();
  }

  /// Bekleyen disk yazmalarının bitmesini bekler.
  Future<void> flush() => _io;

  /// Paylaşılacak dosyanın tam metni.
  String export({required List<String> environment}) => <String>[
    'openTO66 teşhis günlüğü',
    ...environment,
    '---',
    ..._lines,
    '',
  ].join('\n');

  void _trim() {
    if (_lines.length > capacity) {
      _lines.removeRange(0, _lines.length - capacity);
    }
  }

  /// Arka arkaya gelen olaylar tek yazmada birleşir.
  void _save() {
    final file = _file;
    if (file == null || _dirty) return;
    _dirty = true;
    _io = _io.then((_) async {
      _dirty = false;
      try {
        await file.writeAsString(_lines.join('\n'), flush: true);
      } on Object {
        // Disk dolu vb.: günlük uygulamayı asla düşürmez.
      }
    });
  }

  static String _stamp(DateTime t) {
    String p(int v, [int w = 2]) => v.toString().padLeft(w, '0');
    return '${t.year}-${p(t.month)}-${p(t.day)} '
        '${p(t.hour)}:${p(t.minute)}:${p(t.second)}.${p(t.millisecond, 3)}';
  }
}

/// Dosya adı: `opento66-gunluk-20270101-093000.txt`.
String diagFileName(DateTime t) {
  String p(int v) => v.toString().padLeft(2, '0');
  return 'opento66-gunluk-${t.year}${p(t.month)}${p(t.day)}-'
      '${p(t.hour)}${p(t.minute)}${p(t.second)}.txt';
}

/// Yakalanmamış hata: yalnızca tür ve uygulamanın kendi kaynak konumları.
/// Hata metni yazılmaz (adres, kimlik ya da sunucu yanıtı taşıyabilir).
String describeError(Object error, StackTrace? stack) {
  final frames = RegExp(r'package:opento66/[\w/]+\.dart:\d+')
      .allMatches('${stack ?? ''}')
      .take(6)
      .map((m) => m[0])
      .join(' < ');
  return frames.isEmpty
      ? '${error.runtimeType}'
      : '${error.runtimeType} $frames';
}

/// Serbest metinden kimlik, sır ve adres sayılabilecek her şeyi çıkarır.
/// Sıra önemlidir: bütün yapılar (JSON, URL) parçalarından önce işlenir.
String sanitizeDiagText(String text) {
  var out = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  RegExp re(String source) => RegExp(source, caseSensitive: false);

  out = out
      // JSON içeriği hiç yazılmaz (kesik olsa bile).
      .replaceAll(re(r'[\[{]\s*[\[{"].*'), '<json>')
      .replaceAll(re(r'\{[^{}]*:[^{}]*\}'), '<json>')
      .replaceAll(re(r'-----BEGIN.*?(-----END[A-Z ]*-----|$)'), '<sertifika>')
      .replaceAll(re(r'bearer\s+\S+'), 'Bearer <token>')
      // URL: şema ve yol kalır; kullanıcı bilgisi, host, sorgu ve parça gider.
      .replaceAllMapped(
        re(r'\b([a-z][a-z0-9+.-]*)://[^\s/?#]*(/[^\s?#]*)?([?#]\S*)?'),
        (m) => '${m[1]}://<host>${m[2] ?? ''}',
      )
      // Kişi ve cihaz adları boşluk içerebilir: ayraca kadar hepsi gider.
      .replaceAllMapped(
        re(
          r'(?<![\w])(full_?name|first_?name|last_?name|device_?name|name|'
          r'ad|soyad|isim|cihaz adı)("?\s*[=:]\s*)[^,;|]+',
        ),
        (m) => '${m[1]}${m[2]}<gizli>',
      )
      .replaceAllMapped(
        re(
          r'(?<![a-z])((?:access|refresh|id)?_?token|password|passwd|parola|'
          r'şifre|(?:client_?)?secret|code(?:_verifier)?|client_?id|'
          r'account_?id|tru_?id|user_?id|vin|cookie|api_?key|authorization)'
          r'''("?\s*[=:]\s*)("[^"]*"|'[^']*'|[^\s,;&]+)''',
        ),
        (m) => '${m[1]}${m[2]}<gizli>',
      )
      .replaceAll(re(r'[^\s<>(),;:=]+@[^\s<>(),;]+'), '<e-posta>')
      .replaceAll(re(r'\b(?:[0-9a-f]{2}[:-]){5}[0-9a-f]{2}\b'), '<mac>')
      .replaceAll(re(r'\b(?:\d{1,3}\.){3}\d{1,3}(?::\d+)?\b'), '<ip>')
      .replaceAll(
        re(r'\b(?:[0-9a-f]{1,4}:){3,7}[0-9a-f]{1,4}\b|[0-9a-f:]*::[0-9a-f]+'),
        '<ip>',
      )
      .replaceAll(
        re(
          r'\b(?:[a-z0-9-]+\.)+(?!(?:dart|kt|swift|txt|log|json)\b)'
          r'[a-z]{2,}\b(?::\d+)?',
        ),
        '<host>',
      )
      .replaceAll(re(r'\blocalhost(?::\d+)?\b'), '<host>');

  // Ortak süzgeç: JWT, UUID, VIN, uzun hex ve base64.
  out = sanitizeServerText(out, maxLength: 1 << 20);

  out = out
      // Harf ve rakam karışık uzun diziler: kimlik, seri no, anahtar parçası.
      .replaceAll(
        re(r'\b(?=[a-z0-9_-]*\d)(?=[a-z0-9_-]*[a-z])[a-z0-9_-]{12,}\b'),
        '<kimlik>',
      )
      .replaceAll(re(r'(?:\+|\b)\d[\d ()-]{8,}\d\b'), '<telefon>')
      // Kalan uzun sayılar: yalnız son 4 hane.
      .replaceAllMapped(
        re(r'\d{6,}'),
        (m) => '…${m[0]!.substring(m[0]!.length - 4)}',
      );

  return out.length > 300 ? '${out.substring(0, 299)}…' : out;
}
