import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/climate/climate_model.dart';
import 'package:opento66/src/climate/climate_providers.dart';
import 'package:opento66/src/climate/climate_sessions.dart';
import 'package:opento66/src/climate/climate_store.dart';
import 'package:opento66/src/cloud/models.dart';
import 'package:opento66/src/cloud/vin_service.dart';
import 'package:opento66/src/notifications/notification_providers.dart';
import 'package:opento66/src/notifications/notifier.dart';
import 'package:opento66/src/theme/app_theme.dart';
import 'package:opento66/src/ui/climate_plans_screen.dart';
import 'package:opento66/src/ui/climate_screen.dart';
import 'package:opento66/src/ui/home_controls.dart';
import 'package:opento66/src/ui/ui_providers.dart';

import 'support.dart';

const _vin = 'TESTVIN0000000001';

class Ui {
  Ui({bool ios = false}) {
    sessions = ClimateSessions(
      store: store,
      platform: platform,
      readDuration: () => duration,
      writeDuration: (d) async => duration = d,
      clock: () => now,
      tick: ios ? () async {} : null,
    );
  }

  final store = MemoryClimateStore(
    ClimateData(vehicleKey: vehicleKeyFor(_vin)),
  );
  final platform = FakePlatform();
  late final ClimateSessions sessions;
  ClimateDuration duration = ClimateDuration.m15;
  final now = DateTime(2027, 1, 4, 7);
  NotifyPermission permission = NotifyPermission.granted;

  Future<void> pump(
    WidgetTester t,
    Widget screen, {
    double width = 390,
    double scale = 1,
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(width, 2600);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          selectedVehicleProvider.overrideWith((ref) => VinEntry(vin: _vin)),
          climateSessionsProvider.overrideWith((ref) => sessions),
          climateStatusProvider.overrideWith(
            (ref) async =>
                const ClimateStatus(available: true, activate: false),
          ),
          vehicleSummaryProvider.overrideWith(
            (ref) async => throw StateError('yok'),
          ),
          notificationPermissionProvider.overrideWith(
            (ref) async => permission,
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: screen,
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> session(ClimateDuration d) async {
    duration = d;
    await sessions.begin(vehicleKeyFor(_vin), 22);
  }
}

void main() {
  testWidgets('süre hapları seçimi saklar; 15 dk varsayılan', (t) async {
    final ui = Ui();
    await ui.pump(t, const ClimateScreen());
    for (final d in ClimateDuration.values) {
      expect(find.text(d.label), findsOneWidget);
    }
    expect(find.byKey(const Key('climate_session_line')), findsNothing);
    await t.tap(find.byKey(const Key('climate_duration_h2')));
    await t.pumpAndSettle();
    expect(ui.duration, ClimateDuration.h2);
  });

  testWidgets('süren oturum anlatılır ve bırakılabilir', (t) async {
    final ui = Ui();
    await ui.session(ClimateDuration.h1);
    await ui.pump(t, const ClimateScreen());
    expect(find.textContaining("08:00'e kadar açık tutulacak"), findsOneWidget);
    await t.tap(find.byKey(const Key('climate_session_cancel')));
    await t.pumpAndSettle();
    expect(ui.store.data.session, isNull);
    expect(find.byKey(const Key('climate_session_line')), findsNothing);
  });

  testWidgets('süresiz: güvenlik sınırı yazılır', (t) async {
    final ui = Ui();
    await ui.session(ClimateDuration.untilOff);
    await ui.pump(t, const ClimateScreen());
    expect(find.textContaining('en geç 13:00'), findsOneWidget);
    expect(find.textContaining('En fazla 6 saat'), findsOneWidget);
  });

  testWidgets('alarm izni yoksa açıkça söylenir', (t) async {
    final ui = Ui()
      ..platform.allowed = false
      ..duration = ClimateDuration.h1;
    await ui.sessions.savePlan(
      ClimatePlan(
        slot: -1,
        vehicleKey: vehicleKeyFor(_vin),
        hour: 7,
        minute: 30,
      ),
    );
    await ui.pump(t, const ClimateScreen());
    expect(find.byKey(const Key('climate_alarm_note')), findsOneWidget);
    expect(find.textContaining('Planlar çalışmıyor'), findsOneWidget);
    await ui.pump(t, const ClimatePlansScreen());
    expect(find.textContaining('Çalışmaz: alarm izni yok'), findsOneWidget);
    await t.tap(find.text('İzin ver'));
    await t.pumpAndSettle();
    expect(ui.platform.requests, 1);
  });

  testWidgets('bildirim izni yoksa not düşülür', (t) async {
    final ui = Ui()
      ..permission = NotifyPermission.denied
      ..duration = ClimateDuration.h1;
    await ui.pump(t, const ClimateScreen());
    expect(find.byKey(const Key('climate_notify_note')), findsOneWidget);
  });

  testWidgets('iOS: arka planda açılamadığı açıkça yazar', (t) async {
    final ui = Ui(ios: true)..duration = ClimateDuration.h1;
    await ui.pump(t, const ClimateScreen());
    expect(find.textContaining('arka planda komut göndermeye'), findsOneWidget);
    await ui.pump(t, const ClimatePlansScreen());
    expect(find.textContaining('yalnızca hatırlatma gelir'), findsOneWidget);
    expect(find.byKey(const Key('climate_battery_note')), findsNothing);
  });

  testWidgets('plan ekle, kapat, sil', (t) async {
    final ui = Ui();
    await ui.pump(t, const ClimatePlansScreen());
    expect(find.text('Henüz plan yok.'), findsOneWidget);
    await t.tap(find.byKey(const Key('climate_plan_add')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('climate_plan_day_1')));
    await t.tap(find.byKey(const Key('climate_plan_plus')));
    await t.tap(find.byKey(const Key('climate_duration_m30')));
    await t.enterText(find.byKey(const Key('climate_plan_label')), 'İş');
    await t.tap(find.byKey(const Key('climate_plan_save')));
    await t.pumpAndSettle();
    final plan = ui.store.data.plans.single;
    expect((plan.hour, plan.minute, plan.target), (7, 30, 22.0));
    expect(plan.days, {1});
    expect(plan.duration, ClimateDuration.m30);
    expect(find.textContaining('Sıradaki: Bugün 07:30'), findsOneWidget);
    await t.tap(find.byKey(const Key('climate_plan_switch_0')));
    await t.pumpAndSettle();
    expect(ui.store.data.plans.single.enabled, isFalse);
    expect(ui.platform.last.armed, isEmpty);
    await t.tap(find.byKey(const Key('climate_plan_0')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('climate_plan_delete')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('climate_plan_delete_ok')));
    await t.pumpAndSettle();
    expect(ui.store.data.plans, isEmpty);
  });

  testWidgets('344 px ve büyük yazıda taşma yok', (t) async {
    for (final scale in [1.0, 1.6, 2.0]) {
      final ui = Ui(ios: true)
        ..platform.allowed = false
        ..permission = NotifyPermission.denied;
      await ui.session(ClimateDuration.untilOff);
      ui.platform.allowed = true;
      await ui.session(ClimateDuration.untilOff);
      ui.platform.allowed = false;
      await ui.sessions.savePlan(
        ClimatePlan(
          slot: -1,
          vehicleKey: vehicleKeyFor(_vin),
          hour: 7,
          minute: 30,
          days: const {1, 2, 3, 4, 6},
          duration: ClimateDuration.untilOff,
          label: 'Uzunca bir plan adı burada',
        ),
      );
      await ui.pump(t, const ClimateScreen(), width: 344, scale: scale);
      expect(t.takeException(), isNull, reason: 'iklim $scale');
      await ui.pump(t, const ClimatePlansScreen(), width: 344, scale: scale);
      expect(t.takeException(), isNull, reason: 'planlar $scale');
      await t.tap(find.byKey(const Key('climate_plan_0')));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull, reason: 'düzenleme $scale');
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets('ana ekran kartı bitiş saatini gösterir', (t) async {
    final ui = Ui();
    await ui.session(ClimateDuration.h1);
    await ui.pump(
      t,
      const Scaffold(body: ClimateCard(inside: null, outside: null)),
      width: 344,
    );
    expect(find.text("08:00'e kadar"), findsOneWidget);
    expect(t.takeException(), isNull);
    unawaited(ui.sessions.cancel('test'));
    await t.pumpAndSettle();
    expect(find.text('İç — · Dış —'), findsOneWidget);
  });
}
