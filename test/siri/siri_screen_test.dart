import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/auth/auth_controller.dart';
import 'package:opento66/src/auth/token_store.dart';
import 'package:opento66/src/siri/siri_screen.dart';
import 'package:opento66/src/theme/app_theme.dart';
import 'package:opento66/src/ui/appearance/appearance_providers.dart';
import 'package:opento66/src/ui/settings_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  for (final (name, theme) in [
    ('açık', AppTheme.light()),
    ('koyu', AppTheme.dark()),
  ]) {
    testWidgets('320 nokta, $name tema: taşmadan açılır', (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(theme: theme, home: const SiriScreen()),
      );
      await tester.pump();
      expect(find.text('Siri ve Kestirmeler'), findsOneWidget);
      for (var i = 0; i < 8; i++) {
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -400));
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(tester.takeException(), isNull);
    });
  }

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets('Ayarlar satırı yalnızca iPhone\'da: ${platform.name}', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      tester.view.physicalSize = const Size(900, 4200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const SettingsScreen(),
          ),
        ),
      );
      await tester.pump();
      expect(
        find.byKey(const Key('siri_row')),
        platform == TargetPlatform.iOS ? findsOneWidget : findsNothing,
      );
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
