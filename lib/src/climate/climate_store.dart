/// Oturum ve plan kaydı (tek dosya) ile izolatlar arası kilit.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'climate_model.dart';

/// Kilidi bırakır.
typedef ClimateRelease = Future<void> Function();

abstract class ClimateLock {
  /// [timeout] içinde alınamazsa `null`.
  Future<ClimateRelease?> acquire(Duration timeout);
}

/// Dosya "oluştur-sil" kilidi (bkz. `auth/auth_lock.dart`). Gönderim dakikalar
/// sürebildiği için sahibi dosyayı düzenli tazeler; uygulama öldürülürse
/// tazeleme durur ve kilit [staleAfter] sonra kırılır.
class FileClimateLock implements ClimateLock {
  FileClimateLock(
    this.directory,
    this.name, {
    this.staleAfter = const Duration(seconds: 30),
    this.beat = const Duration(seconds: 5),
    this.poll = const Duration(milliseconds: 100),
  });

  final Future<Directory> Function() directory;
  final String name;
  final Duration staleAfter;
  final Duration beat;
  final Duration poll;

  static final Random _random = Random();

  @override
  Future<ClimateRelease?> acquire(Duration timeout) async {
    final dir = await directory();
    await dir.create(recursive: true);
    final file = File('${dir.path}/$name.lock');
    final token = '${_random.nextInt(1 << 32)}';
    final waited = Stopwatch()..start();
    final unchanged = Stopwatch();
    String? seen;
    while (true) {
      try {
        await file.create(exclusive: true);
        await file.writeAsString('$token:0');
        break;
      } on FileSystemException {
        // Başkası tutuyor.
      }
      try {
        final content = await file.readAsString();
        if (content != seen) {
          seen = content;
          unchanged
            ..reset()
            ..start();
        }
        // Yeniden başlatmadan kalan kilit beklenmeden kırılır.
        final old =
            DateTime.now().difference(await file.lastModified()) >
            staleAfter * 4;
        if (old || unchanged.elapsed >= staleAfter) {
          await file.delete();
          seen = null;
          continue;
        }
      } on FileSystemException {
        continue; // Az önce bırakıldı.
      }
      if (waited.elapsed >= timeout) return null;
      await Future<void>.delayed(poll);
    }

    Future<bool> mine() async {
      try {
        return (await file.readAsString()).startsWith('$token:');
      } on FileSystemException {
        return false;
      }
    }

    var count = 0;
    var writing = Future<void>.value();
    final timer = Timer.periodic(beat, (_) {
      writing = writing.then((_) async {
        try {
          if (await mine()) await file.writeAsString('$token:${++count}');
        } on FileSystemException {
          // Bir sonraki tazelemede yeniden denenir.
        }
      });
    });
    return () async {
      timer.cancel();
      await writing;
      if (!await mine()) return;
      try {
        await _retry(file.delete);
      } on FileSystemException {
        // Zaten silinmiş; kaldıysa bayatlayınca kırılır.
      }
    };
  }
}

/// Dosyayı o an başka bir okuyan tutuyorsa (Windows) kısa aralıkla yeniden.
Future<void> _retry(Future<Object?> Function() action) async {
  for (var i = 0; ; i++) {
    try {
      await action();
      return;
    } on PathNotFoundException {
      rethrow;
    } on FileSystemException {
      if (i >= 20) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }
}

/// Tek izolatlı kilit (testler).
class MemoryClimateLock implements ClimateLock {
  Completer<void>? _held;

  bool get held => _held != null;

  @override
  Future<ClimateRelease?> acquire(Duration timeout) async {
    while (_held != null) {
      var expired = false;
      await _held!.future.timeout(timeout, onTimeout: () => expired = true);
      if (expired) return null;
    }
    final mine = _held = Completer<void>();
    return () async {
      if (!identical(_held, mine)) return;
      _held = null;
      mine.complete();
    };
  }
}

abstract class ClimateStore {
  Future<ClimateData> read();

  /// Okuyup değiştirip yazar; başka izolat araya giremez.
  Future<ClimateData> update(ClimateData Function(ClimateData data) change);
}

/// Her okuma diskten yapılır; yazma geçici dosya + yeniden adlandırmadır.
class FileClimateStore implements ClimateStore {
  FileClimateStore(this.directory, {void Function(String line)? log})
    : _log = log ?? ((_) {}),
      _lock = FileClimateLock(
        directory,
        'state',
        staleAfter: const Duration(seconds: 10),
        beat: const Duration(seconds: 2),
        poll: const Duration(milliseconds: 20),
      );

  final Future<Directory> Function() directory;
  final void Function(String line) _log;
  final FileClimateLock _lock;

  Future<File> _file() async => File('${(await directory()).path}/state.json');

  @override
  Future<ClimateData> read() async {
    final file = await _file();
    try {
      if (!await file.exists()) return const ClimateData();
      return ClimateData.fromJson(jsonDecode(await file.readAsString()));
    } on Object catch (e) {
      // Bozuk kayıt boş sayılır: komut gönderilmez.
      _log('kayıt okunamadı (${e.runtimeType}), boş sayılıyor');
      return const ClimateData();
    }
  }

  @override
  Future<ClimateData> update(
    ClimateData Function(ClimateData data) change,
  ) async {
    final release = await _lock.acquire(const Duration(seconds: 20));
    if (release == null) throw const FileSystemException('klima kaydı kilitli');
    try {
      final old = await read();
      final next = change(old);
      if (identical(next, old)) return old;
      final file = await _file();
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(jsonEncode(next.toJson()), flush: true);
      await _retry(() => temp.rename(file.path));
      return next;
    } finally {
      await release();
    }
  }
}

/// Bellekte kayıt (testler). Dosyadaki gibi JSON'dan geçirir.
class MemoryClimateStore implements ClimateStore {
  MemoryClimateStore([this.data = const ClimateData()]);

  ClimateData data;

  @override
  Future<ClimateData> read() async => data;

  @override
  Future<ClimateData> update(
    ClimateData Function(ClimateData data) change,
  ) async {
    final next = change(data);
    if (identical(next, data)) return data;
    return data = ClimateData.fromJson(jsonDecode(jsonEncode(next.toJson())));
  }
}
