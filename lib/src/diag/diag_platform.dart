/// Teşhis günlüğünün platforma dokunan kısmı: kalıcı dosya, ortam bilgisi ve
/// dışa aktarılan dosyanın kullanıcının erişebileceği yere yazılması.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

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
  return <String>[
    'Uygulama: $kDiagAppVersion',
    'Platform: ${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
    if (model != null) 'Cihaz: $model',
  ];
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
