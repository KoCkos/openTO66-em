/// Teşhis günlüğünün platforma dokunan kısmı: kalıcı dosya, ortam bilgisi ve
/// dışa aktarılan dosyanın kullanıcının erişebileceği yere yazılması.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core/api_fields.dart';
import '../core/api_profile.dart';
import 'diag_log.dart';

/// Android: cihaz modeli ve İndirilenler'e kaydetme (`MainActivity`).
const MethodChannel kDiagChannel = MethodChannel('dev.opento66/diag');

bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// Günlük dosyasının başına yazılan ortam satırları.
Future<List<String>> diagEnvironment() async {
  String? model;
  if (_android) {
    try {
      model = await kDiagChannel.invokeMethod<String>('model');
    } on Object {
      // Model bilinmiyorsa satır atlanır.
    }
  }
  final profile = ApiProfile.active;
  return <String>[
    'Uygulama: $kDiagAppVersion',
    'Platform: ${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
    if (model != null) 'Cihaz: $model',
    profile == null
        ? 'API dosyası: yok'
        : 'API dosyası: var, '
              '${apiFilledFieldCount(jsonDecode(profile.source) as Map)}/'
              '${kApiFieldNames.length} alan dolu',
  ];
}

/// Arka plana geçiş ve öne dönüş; arka plana geçerken bekleyen satırlar yazılır.
class DiagLifecycleObserver with WidgetsBindingObserver {
  DiagLifecycleObserver([DiagLog? log]) : _log = log ?? DiagLog.instance;

  final DiagLog _log;
  bool _background = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && !_background) {
      _background = true;
      _log.add('UYGULAMA', 'arka plana geçti');
      unawaited(_log.flush());
    } else if (state == AppLifecycleState.resumed && _background) {
      _background = false;
      _log.add('UYGULAMA', 'öne geldi');
    }
  }
}

/// Uygulama açılışında: kalıcı dosyayı bağlar ve yakalanmamış hataları yazar.
Future<void> startDiagnostics() async {
  final previousFlutter = FlutterError.onError;
  FlutterError.onError = (details) {
    DiagLog.instance.add(
      'HATA',
      describeError(details.exception, details.stack),
    );
    previousFlutter?.call(details);
  };
  final previousPlatform = PlatformDispatcher.instance.onError;
  PlatformDispatcher.instance.onError = (error, stack) {
    DiagLog.instance.add('HATA', describeError(error, stack));
    return previousPlatform?.call(error, stack) ?? false;
  };
  try {
    final support = await getApplicationSupportDirectory();
    await DiagLog.instance.attach(Directory('${support.path}/diag'));
  } on Object {
    // Platform yoksa (test) günlük yalnız bellekte tutulur.
  }
  WidgetsBinding.instance.addObserver(DiagLifecycleObserver());
  DiagLog.instance.add('UYGULAMA', 'Açıldı, sürüm $kDiagAppVersion');
}

/// Günlüğü dosyaya yazar ve kullanıcıya gösterilecek konumu döndürür.
Future<String> saveDiagFile(String name, String content) async {
  if (_android) {
    final where = await kDiagChannel.invokeMethod<String>('save', {
      'name': name,
      'content': content,
    });
    return where!;
  }
  final dir = await getApplicationDocumentsDirectory();
  final file = File('${dir.path}/$name');
  await file.writeAsString(content, flush: true);
  return defaultTargetPlatform == TargetPlatform.iOS
      ? "Dosyalar › iPhone'umda › openTO66 › $name"
      : file.path;
}

/// Paylaşım sayfasının sonucu.
enum DiagShareResult { shared, dismissed, unavailable }

typedef DiagShare = Future<DiagShareResult> Function(
  String name,
  String content,
  Rect? origin,
);

/// Günlüğü sistemin paylaşım sayfasına verir; testler sahtesini koyar.
DiagShare shareDiagFile = shareDiagFileWithSystem;

/// Paylaşılacak dosyayı geçici klasöre yazar; önceki dosyalar silinir.
Future<File> writeDiagShareFile(
  Directory temp,
  String name,
  String content,
) async {
  final dir = Directory('${temp.path}/diag-paylas');
  if (await dir.exists()) await dir.delete(recursive: true);
  await dir.create(recursive: true);
  return File('${dir.path}/$name').writeAsString(content, flush: true);
}

/// Metin olarak değil dosya olarak eklenir: mesaj uygulamaları belge alır.
/// [origin] iPad'de paylaşım penceresinin açılacağı yerdir.
Future<DiagShareResult> shareDiagFileWithSystem(
  String name,
  String content,
  Rect? origin,
) async {
  final file = await writeDiagShareFile(
    await getTemporaryDirectory(),
    name,
    content,
  );
  final result = await SharePlus.instance.share(
    ShareParams(
      files: [XFile(file.path, mimeType: 'text/plain')],
      subject: 'openTO66 teşhis günlüğü',
      sharePositionOrigin: origin,
    ),
  );
  return switch (result.status) {
    ShareResultStatus.success => DiagShareResult.shared,
    ShareResultStatus.dismissed => DiagShareResult.dismissed,
    ShareResultStatus.unavailable => DiagShareResult.unavailable,
  };
}
