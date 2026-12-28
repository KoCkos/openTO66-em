/// Teşhis günlüğü: kullanıcının geliştiriciye gönderebileceği olay akışı.
///
/// GÜVENLİK KURALI: bu günlük herkese açık paylaşılabilir. İki katman vardır:
///  1. Çağıran yalnızca sabit metin, enum adı, sayısal kod ve hata TÜRÜ yazar;
///     API dosyasının değerlerini, adres, yol, kimlik veya ad yazmaz. API
///     dosyasından yalnızca herkese açık alan ADI yazılabilir
///     (`paths.vehicleInfo` gibi). Tek istisna, sunucunun kısa hata mesajıdır:
///     önce [scrubServerMessage] ile ayıklanır.
///  2. Her satır yazılmadan önce [sanitizeDiagText] süzgecinden geçer. Süzgeç
///     yalnız sabit listedeki alan adlarına ([kApiFieldNames]) dokunmaz.
/// Süzgeç kişi adlarını tanıyamaz (yalnız `ad: …` gibi etiketliyse); bu yüzden
/// birinci katman esastır.
library;

import 'dart:async';
import 'dart:io';

import '../core/api_fields.dart';
import '../core/mask.dart';

/// Uygulama sürümü; `pubspec.yaml` ile eşitliği testle denetlenir.
const String kDiagAppVersion = '0.2.1+3';

/// Halka tampon: en çok [capacity] satır tutar; [attach] sonrası diske de yazar.
///
/// Art arda gelen aynı ileti tek satırda sayılır. Disk yazmaları [saveDelay]
/// boyunca biriktirilir; [flush] hemen yazar.
class DiagLog {
  DiagLog({
    this.capacity = 1500,
    this.saveDelay = const Duration(milliseconds: 500),
    this._clock = DateTime.now,
  });

  static final DiagLog instance = DiagLog();

  final int capacity;
  final Duration saveDelay;
  final DateTime Function() _clock;
  final List<String> _lines = <String>[];
  File? _file;
  File? _background;

  /// Arka plan izolatında: satırlar ortak dosyanın sonuna eklenir.
  bool _append = false;
  Timer? _timer;
  bool _dirty = false;
  Future<void> _io = Future<void>.value();
  String? _lastEntry;
  int _repeat = 1;

  /// Diske yapılan yazma sayısı (testler için).
  int writeCount = 0;

  List<String> get lines => List<String>.unmodifiable(_lines);

  /// Bir olay ekler. Asla hata fırlatmaz.
  void add(String tag, String message) {
    final entry = '[$tag] ${sanitizeDiagText(message)}';
    final stamp = _stamp(_clock());
    if (entry == _lastEntry && _lines.isNotEmpty) {
      _repeat++;
      _lines.last = '$stamp $entry ($_repeat kez)';
    } else {
      _lastEntry = entry;
      _repeat = 1;
      _lines.add('$stamp $entry');
      _trim();
    }
    if (_append) _appendLine(_lines.last);
    _save();
    // Uygulama hatadan sonra kapanabilir: beklemeden yazılır.
    if (tag == 'HATA') _write();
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
      _background = File('${dir.path}/$_backgroundName');
      _save();
    } on Object {
      // Dosya okunamıyorsa günlük yalnız bellekte tutulur.
    }
  }

  static const String _backgroundName = 'diag-arka.log';

  /// Alarm ve iş izolatları için. Ana günlük dosyasını yeniden yazmaz, yalnız
  /// ayrı dosyaya ekler; böylece izolatlar birbirinin satırlarını silmez.
  /// [export] çağrılmadan önce [readBackground] ile birleştirilir. Ana izolatta
  /// ([attach] yapılmışsa) etkisizdir.
  Future<void> attachBackground(Directory dir) async {
    if (_file != null || _append) return;
    try {
      await dir.create(recursive: true);
      final file = File('${dir.path}/$_backgroundName');
      if (await file.exists() && await file.length() > 200 * 1024) {
        final old = await file.readAsLines();
        await file.writeAsString('${old.skip(old.length ~/ 2).join('\n')}\n');
      }
      _background = file;
      _append = true;
    } on Object {
      // Günlük uygulamayı asla düşürmez.
    }
  }

  void _appendLine(String line) {
    try {
      _background!.writeAsStringSync('$line\n', mode: FileMode.append);
    } on Object {
      // Disk dolu vb.
    }
  }

  /// Arka plan izolatlarının satırları.
  Future<List<String>> readBackground() async {
    final file = _background;
    try {
      if (file == null || !await file.exists()) return const [];
      return [
        for (final l in await file.readAsLines())
          if (l.isNotEmpty) l,
      ];
    } on Object {
      return const [];
    }
  }

  Future<void> clear() {
    try {
      final other = _background;
      if (other != null && other.existsSync()) other.deleteSync();
    } on Object {
      // Silinemezse sonraki temizlemede.
    }
    _lines.clear();
    _lastEntry = null;
    _save();
    return flush();
  }

  /// Bekleyen satırları hemen diske yazar ve yazmanın bitmesini bekler.
  Future<void> flush() {
    if (_file == null) return Future<void>.value();
    _write();
    return _io;
  }

  /// Paylaşılacak dosyanın tam metni.
  String export({
    required List<String> environment,
    List<String> background = const [],
  }) {
    // Satırlar zaman damgasıyla başlar: damgaya göre birleştirilir.
    final all = background.isEmpty
        ? _lines
        : ([..._lines, ...background]..sort(
            (a, b) => a
                .substring(0, a.length < 23 ? a.length : 23)
                .compareTo(b.substring(0, b.length < 23 ? b.length : 23)),
          ));
    return <String>[
      'openTO66 teşhis günlüğü',
      ...environment,
      'Satır: ${all.length}',
      '---',
      ...all,
      '',
    ].join('\n');
  }

  void _trim() {
    if (_lines.length > capacity) {
      _lines.removeRange(0, _lines.length - capacity);
    }
  }

  void _save() {
    if (_file == null) return;
    _dirty = true;
    _timer ??= Timer(saveDelay, _write);
  }

  void _write() {
    _timer?.cancel();
    _timer = null;
    final file = _file;
    if (file == null || !_dirty) return;
    _dirty = false;
    _io = _io.then((_) async {
      try {
        writeCount++;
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

/// Hata metninden yalnız Apple'ın Bluetooth hata alanı ve numarası; yoksa boş.
/// `Code=` biçimi süzgeçte sır sayıldığı için "kod" diye yazılır.
String appleErrorCodes(Object? error) {
  final found = RegExp(r'\b(CB(?:ATT)?ErrorDomain) Code=(\d{1,4})\b')
      .allMatches('$error')
      .map((m) => '${m[1]} kod ${m[2]}')
      .toSet();
  return found.isEmpty ? '' : ' ${found.join(', ')}';
}

/// Ağ hatasının türü; hata metni (adres içerebilir) yazılmaz.
String describeNetworkError(Object error) {
  if (error is TimeoutException) return 'zaman aşımı';
  if (error is HandshakeException || error is TlsException) {
    return 'TLS (güvenli bağlantı) hatası';
  }
  if (error is SocketException) {
    final code = error.osError?.errorCode;
    if (error.message.contains('Failed host lookup')) return 'DNS bulunamadı';
    // Sırasıyla Linux/Android, Apple ve Windows numaraları.
    return switch (code) {
      111 || 61 || 1225 || 10061 => 'bağlantı reddedildi',
      110 || 60 || 121 || 10060 => 'zaman aşımı',
      101 || 113 || 51 || 65 || 10051 || 10065 => 'ağa erişilemiyor',
      104 || 54 || 10054 => 'bağlantı koptu',
      _ => 'bağlantı hatası (soket ${code ?? '-'})',
    };
  }
  return '${error.runtimeType}';
}

/// Sunucunun hata mesajını günlüğe yazmadan önce ayıklar: [secrets] (API
/// dosyasının ve isteğin değerleri), yollar, tırnaklı parçalar, JSON, plaka ve
/// koordinat.
String scrubServerMessage(
  String message, {
  Iterable<String> secrets = const <String>[],
}) {
  var out = message;
  final known = secrets.where((s) => s.trim().length >= 3).toSet().toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  for (final s in known) {
    out = out.replaceAll(
      RegExp(RegExp.escape(s), caseSensitive: false),
      '<gizli>',
    );
  }
  return out
      .replaceAll(RegExp(r'\{.*', dotAll: true), '<json>')
      .replaceAll(RegExp(r'"[^"]*("|$)|“[^”]*(”|$)'), '<…>')
      .replaceAll(RegExp(r"(?<!\w)'[^']*'(?!\w)"), '<…>')
      .replaceAll(RegExp(r'/[^\s,;()<>\[\]]+'), '<yol>')
      .replaceAll(RegExp(r'-?\d{1,3}\.\d{3,}'), '<sayı>')
      .replaceAll(RegExp(r'\b\d{2}\s?[A-ZÇĞİÖŞÜ]{1,4}\s?\d{2,5}\b'), '<plaka>');
}

/// Yalnız noktalı şema adları; gerçek bir adresin parçası olan korunmaz.
final RegExp _fieldName = RegExp(
  r'(?<![\w.@-])(?<!//)(?:' +
      kApiFieldNames
          .where((f) => f.contains('.'))
          .map(RegExp.escape)
          .join('|') +
      r''')(?![\w@-])(?!\.\w)(?!\s*["']?\s*[=:])''',
);

/// Serbest metinden kimlik, sır ve adres sayılabilecek her şeyi çıkarır.
/// Sıra önemlidir: bütün yapılar (JSON, URL) parçalarından önce işlenir.
String sanitizeDiagText(String text) {
  var out = text
      .replaceAll(RegExp(r'[\uE000-\uF8FF]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  // Alan adları süzgecin dışında tutulur, sonda geri konur.
  final kept = <String>[];
  out = out.replaceAllMapped(_fieldName, (m) {
    kept.add(m[0]!);
    return '\uE000${String.fromCharCode(0xE100 + kept.length - 1)}\uE001';
  });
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

  out = out.replaceAllMapped(
    RegExp('\uE000(.)\uE001'),
    (m) => kept[m[1]!.codeUnitAt(0) - 0xE100],
  );

  return out.length > 300 ? '${out.substring(0, 299)}…' : out;
}
