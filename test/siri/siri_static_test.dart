// iOS tarafı Windows'ta derlenemediği için kaynak ve proje dosyaları taranır.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/siri/siri_actions.dart';
import 'package:opento66/src/siri/siri_screen.dart';

String _read(String path) =>
    File(path).readAsStringSync().replaceAll('\r\n', '\n');

void main() {
  final swift = _read('ios/Runner/SiriIntents.swift');
  final phrases = [
    for (final block in RegExp(
      r'phrases: \[\n(.*?)\n\s*\]',
      dotAll: true,
    ).allMatches(swift))
      for (final line in RegExp(
        r'^\s*"(.*)",$',
        multiLine: true,
      ).allMatches(block[1]!))
        line[1]!,
  ];
  final intents = {
    for (final block in swift.split('@available(iOS 16.0, *)\n'))
      if (RegExp(r'struct (\w+): AppIntent \{').firstMatch(block) case final m?)
        m[1]!: block,
  };

  test('on eylem, adları Dart ile aynı, uygulamayı açmaz', () {
    expect(intents, hasLength(10));
    final names = [
      for (final b in intents.values)
        RegExp(r'SiriBridge\.shared\.run\("(\w+)"').firstMatch(b)![1]!,
    ];
    expect(names.toSet(), SiriAction.all.toSet());
    for (final b in intents.values) {
      expect(b, contains('static var openAppWhenRun: Bool = false'));
    }
    expect(RegExp(r':\s*AppShortcutsProvider').allMatches(swift), hasLength(1));
    expect(RegExp(r'AppShortcut\(\n').allMatches(swift), hasLength(10));
    for (var t = 16; t <= 30; t++) {
      expect(swift, contains('.d$t: "$t derece"'));
    }
  });

  test('kilit açma, bagaj açma ve çalıştırma telefonun kilidini ister', () {
    const locked = {'KilitAcIntent', 'BagajAcIntent', 'AracCalistirIntent'};
    for (final MapEntry(:key, :value) in intents.entries) {
      final policy = RegExp(r'authenticationPolicy: \S+ = \.(\w+)')
          .firstMatch(value)![1];
      expect(
        policy,
        locked.contains(key)
            ? 'requiresLocalDeviceAuthentication'
            : 'alwaysAllowed',
        reason: key,
      );
    }
    final start = intents['AracCalistirIntent']!;
    expect(
      start.indexOf('requestConfirmation'),
      inInclusiveRange(0, start.indexOf('SiriBridge')),
    );
  });

  test('her cümlede uygulama adı var ve Türkçe karşılığı yazılı', () {
    expect(phrases.length, greaterThanOrEqualTo(30));
    final keys = <String>{};
    for (final p in phrases) {
      expect(p, contains(r'\(.applicationName)'));
      keys.add(
        p
            .replaceAll(r'\(.applicationName)', r'${applicationName}')
            .replaceAll(r'\(\.$temperature)', r'${temperature}'),
      );
    }
    final entries = <String>{};
    for (final line in _read(
      'ios/Runner/tr.lproj/AppShortcuts.strings',
    ).split('\n')) {
      if (line.isEmpty || line.startsWith('/*')) continue;
      final m = RegExp(r'^"([^"]+)" = "([^"]+)";$').firstMatch(line);
      expect(m, isNotNull, reason: line);
      expect(m![2], m[1]);
      expect(entries.add(m[1]!), isTrue, reason: line);
    }
    expect(entries, keys);
  });

  test('ekrandaki örnekler gerçekten tanımlı cümlelerdir', () {
    for (final (_, phrase) in siriExamples) {
      expect(
        phrases.map((p) => p.replaceAll(r'\(.applicationName)', 'openTO66')),
        contains(phrase),
      );
    }
  });

  test('Info.plist: en çok 3 takma ad ve tr yerelleştirmesi', () {
    final plist = _read('ios/Runner/Info.plist');
    expect('<key>INAlternativeAppName</key>'.allMatches(plist), hasLength(3));
    expect(plist, contains('<key>INAlternativeAppNames</key>'));
    expect(plist, contains('<string>tr</string>'));
  });

  test('proje dosyası: parantezler dengeli, yeni kimlikler bağlı', () {
    final p = _read('ios/Runner.xcodeproj/project.pbxproj');
    for (final (open, close) in [('{', '}'), ('(', ')')]) {
      expect(open.allMatches(p).length, close.allMatches(p).length);
    }
    for (var i = 1; i <= 9; i++) {
      final id = '5A11ACCE55000000000000F$i';
      expect(
        RegExp('^\t\t$id .*= \\{', multiLine: true).allMatches(p),
        hasLength(1),
        reason: id,
      );
      expect(id.allMatches(p).length, greaterThanOrEqualTo(2), reason: id);
    }
    for (final name in [
      'SiriBridge.swift in Sources',
      'SiriIntents.swift in Sources',
      'AppShortcuts.strings in Resources',
      'AppIntents.framework in Frameworks',
    ]) {
      expect('$name */'.allMatches(p), hasLength(2), reason: name);
    }
    // iOS 15'te uygulama açılabilsin diye çerçeve zayıf bağlanır.
    expect(p, contains('settings = {ATTRIBUTES = (Weak, ); };'));
    expect(p, contains('\t\t\t\ttr,\n'));
    expect(p, contains('path = tr.lproj/AppShortcuts.strings;'));
  });

  test('ekransız motor tek yerden açılır', () {
    expect(
      _read('lib/main.dart'),
      contains("@pragma('vm:entry-point')\nFuture<void> siriMain()"),
    );
    expect(_read('ios/Runner/WatchInbox.swift'), contains('"siriMain"'));
    expect(
      _read('ios/Runner/SiriBridge.swift'),
      isNot(contains('FlutterEngine(')),
    );
  });
}
