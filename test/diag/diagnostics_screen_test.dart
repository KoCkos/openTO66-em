import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/diag/diag_log.dart';
import 'package:opento66/src/theme/app_theme.dart';
import 'package:opento66/src/ui/diagnostics_screen.dart';

void main() {
  testWidgets('olaylar listelenir ve temizlenir', (tester) async {
    DiagLog.instance.add('BLE', 'durum: ready');
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.light(), home: const DiagnosticsScreen()),
    );
    expect(find.textContaining('durum: ready'), findsOneWidget);
    expect(find.text('Günlüğü dosya olarak kaydet'), findsOneWidget);

    await tester.tap(find.byKey(const Key('diag_clear')));
    await tester.pumpAndSettle();
    expect(find.text('Henüz olay yok.'), findsOneWidget);
  });
}
