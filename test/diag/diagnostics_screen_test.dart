import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/diag/diag_log.dart';
import 'package:opento66/src/diag/diag_platform.dart';
import 'package:opento66/src/theme/app_theme.dart';
import 'package:opento66/src/ui/diagnostics_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('olaylar listelenir ve temizlenir', (tester) async {
    DiagLog.instance.add('BLE', 'durum: ready');
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.light(), home: const DiagnosticsScreen()),
    );
    expect(find.textContaining('durum: ready'), findsOneWidget);
    expect(find.text('Dosya olarak kaydet'), findsOneWidget);

    await tester.tap(find.byKey(const Key('diag_clear')));
    await tester.pumpAndSettle();
    expect(find.text('Henüz olay yok.'), findsOneWidget);
  });

  testWidgets('paylaş önde; dosya adı, içerik ve sonuçlar', (tester) async {
    SharedPreferences.setMockInitialValues({});
    // Cihaz modeli sorusu yanıtsız kalmasın.
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      kDiagChannel,
      (call) async => 'Sahte model',
    );
    String? name;
    String? content;
    Rect? origin;
    var outcome = DiagShareResult.shared;
    var fail = false;
    final real = shareDiagFile;
    addTearDown(() => shareDiagFile = real);
    shareDiagFile = (n, c, o) async {
      name = n;
      content = c;
      origin = o;
      if (fail) throw StateError('x');
      return outcome;
    };
    DiagLog.instance.add('BLE', 'durum: ready');
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.light(), home: const DiagnosticsScreen()),
    );
    double top(String key) => tester.getTopLeft(find.byKey(Key(key))).dy;
    expect(top('diag_share'), lessThan(top('diag_save')));
    expect(top('diag_save'), lessThan(top('diag_clear')));

    Future<void> share() async {
      await tester.tap(find.byKey(const Key('diag_share')));
      await tester.pumpAndSettle();
    }

    await share();
    expect(name, matches(r'^opento66-gunluk-\d{8}-\d{6}\.txt$'));
    expect(content, contains('durum: ready'));
    expect(content, contains('API dosyası: var, '));
    expect(content, contains('Arka plan izleme: kapalı'));
    expect(content, contains('Satır: '));
    expect(origin!.isEmpty, isFalse);
    expect(find.byKey(const Key('diag_result')), findsNothing);

    outcome = DiagShareResult.dismissed;
    await share();
    expect(find.text('Paylaşım iptal edildi.'), findsOneWidget);

    outcome = DiagShareResult.unavailable;
    await share();
    expect(find.textContaining('sonucu alınamadı'), findsOneWidget);

    fail = true;
    await share();
    expect(find.textContaining('Paylaşılamadı'), findsOneWidget);
  });
}
