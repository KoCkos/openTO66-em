/// Düğmenin sürdürme oturumuyla bağı: kurulur, silinir, hedef güncellenir.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/climate/climate_model.dart';
import 'package:opento66/src/climate/climate_providers.dart';
import 'package:opento66/src/climate/climate_sessions.dart';
import 'package:opento66/src/climate/climate_store.dart';
import 'package:opento66/src/cloud/climate_grpc.dart';
import 'package:opento66/src/cloud/climate_service.dart';
import 'package:opento66/src/cloud/cloud_providers.dart';
import 'package:opento66/src/cloud/models.dart';
import 'package:opento66/src/cloud/vin_service.dart';
import 'package:opento66/src/ui/climate_control.dart';
import 'package:opento66/src/ui/ui_providers.dart';

import 'support.dart';

const _vin = 'TESTVIN0000000001';

class _Service implements ClimateService {
  _Service(this.store);

  final MemoryClimateStore store;
  final script = <Object>[];
  final open = <Completer<ClimateCommandOutcome>>[];
  ClimateStatus status = const ClimateStatus(available: true, activate: false);

  /// Her gönderim anında kayıttaki oturum.
  final sent = <(bool, ClimateSession?)>[];

  @override
  Future<ClimateStatus> fetchStatus(String vin) async => status;

  @override
  Future<ClimateCommandOutcome> sendCommand(
    String vin,
    bool activate,
    double tempC,
  ) async {
    sent.add((activate, store.data.session));
    if (script.isEmpty) {
      open.add(Completer<ClimateCommandOutcome>());
      return open.last.future;
    }
    final next = script.removeAt(0);
    if (next is ClimateCommandOutcome) return next;
    throw next;
  }
}

class _Env {
  _Env(this.t, {this.duration = ClimateDuration.h1}) {
    service = _Service(store);
    sessions = ClimateSessions(
      store: store,
      platform: platform,
      readDuration: () => duration,
      writeDuration: (d) async => duration = d,
      clock: () => now,
    );
    container = ProviderContainer(
      overrides: [
        selectedVehicleProvider.overrideWith((ref) => VinEntry(vin: _vin)),
        climateServiceProvider.overrideWithValue(service),
        climateClockProvider.overrideWithValue(() => now),
        climateSessionsProvider.overrideWith((ref) => sessions),
        climateSendLockProvider.overrideWithValue(lock),
      ],
    );
    container.listen(climateControlProvider, (_, next) {
      if (next.notice != null) notice = next.notice;
    });
  }

  final WidgetTester t;
  final store = MemoryClimateStore();
  final platform = FakePlatform();
  final lock = MemoryClimateLock();
  ClimateDuration duration;
  late final _Service service;
  late final ClimateSessions sessions;
  late final ProviderContainer container;
  DateTime now = DateTime(2027, 1, 4, 7);
  String? notice;

  ClimateControlController get control =>
      container.read(climateControlProvider.notifier);
  ClimateSession? get session => store.data.session;

  Future<void> wait(Duration d) async {
    now = now.add(d);
    await t.pump(d);
    await t.pump();
  }

  Future<void> tap() async {
    unawaited(control.toggle());
    await wait(const Duration(milliseconds: 100));
  }

  Future<void> close() async {
    container.dispose();
    await t.pump(const Duration(minutes: 1));
  }
}

void main() {
  setUp(() => TestWidgetsFlutterBinding.ensureInitialized());

  testWidgets('15 dk: oturum kurulmaz, davranış aynı', (t) async {
    final e = _Env(t, duration: ClimateDuration.m15);
    e.service.script.add(ClimateCommandOutcome.completed);
    await e.tap();
    expect(e.service.sent.single.$2, isNull);
    expect(e.session, isNull);
    expect(e.platform.last.session, isNull);
    await e.close();
  });

  testWidgets('uzun süre: dokunuşta kurulur, kapatınca komuttan önce biter', (
    t,
  ) async {
    final e = _Env(t);
    e.service.script.addAll([
      ClimateCommandOutcome.completed,
      ClimateCommandOutcome.completed,
    ]);
    await e.tap();
    expect(e.service.sent.single.$2, isNotNull);
    expect(e.session!.vehicleKey, vehicleKeyFor(_vin));
    expect(e.store.data.toJson().toString(), isNot(contains(_vin)));
    await e.tap();
    expect(e.service.sent.last.$1, isFalse);
    expect(e.service.sent.last.$2, isNull, reason: 'önce oturum silinir');
    expect(e.session, isNull);
    await e.close();
  });

  testWidgets('reddedilen ya da bağlanamayan açma oturumu kaldırır', (t) async {
    for (final outcome in <Object>[
      ClimateCommandOutcome.failed,
      const ClimateConnectException(),
    ]) {
      final e = _Env(t);
      e.service.script.add(outcome);
      await e.tap();
      await e.wait(const Duration(seconds: 10));
      expect(e.session, isNull, reason: '$outcome');
      await e.close();
    }
  });

  testWidgets('ulaşılamayan araç: oturum kalır', (t) async {
    final e = _Env(t);
    e.service.script.addAll(List.filled(3, ClimateCommandOutcome.noAnswer));
    await e.tap();
    for (var i = 0; i < 4; i++) {
      await e.wait(const Duration(seconds: 6));
    }
    expect(e.service.sent, hasLength(3));
    expect(e.session, isNotNull);
    await e.close();
  });

  testWidgets('"Denemeyi durdur" oturumu kaldırır', (t) async {
    final e = _Env(t);
    await e.tap();
    await e.wait(const Duration(seconds: 10));
    expect(e.container.read(climateControlProvider).waking, isTrue);
    e.control.stop();
    await e.wait(const Duration(milliseconds: 100));
    expect(e.session, isNull);
    e.service.open.single.complete(ClimateCommandOutcome.noAnswer);
    await e.wait(const Duration(seconds: 1));
    await e.close();
  });

  testWidgets('sıcaklık değişimi hedefi günceller, oturum aynı kalır', (
    t,
  ) async {
    final e = _Env(t);
    e.service.script.addAll([
      ClimateCommandOutcome.completed,
      ClimateCommandOutcome.completed,
    ]);
    await e.tap();
    final id = e.session!.id;
    final sentAt = e.session!.lastSentAt;
    e.control.setTarget(26);
    await e.wait(const Duration(seconds: 3));
    expect(e.session!.id, id);
    expect(e.session!.target, 26);
    expect(e.session!.lastSentAt, sentAt);
    expect(e.service.sent, hasLength(2));
    await e.close();
  });

  testWidgets('saatten istek aynı yoldan geçer', (t) async {
    final e = _Env(t);
    e.service.script.addAll([
      ClimateCommandOutcome.completed,
      ClimateCommandOutcome.completed,
    ]);
    unawaited(e.control.request(on: true, target: 23));
    await e.wait(const Duration(milliseconds: 100));
    expect(e.session!.target, 23);
    unawaited(e.control.request(on: false, target: 23));
    await e.wait(const Duration(milliseconds: 100));
    expect(e.session, isNull);
    await e.close();
  });

  testWidgets('alarm izni yoksa oturum kurulmaz ve söylenir', (t) async {
    final e = _Env(t);
    e.platform.allowed = false;
    e.service.script.add(ClimateCommandOutcome.completed);
    await e.tap();
    expect(e.session, isNull);
    expect(e.notice, contains('Alarm izni'));
    await e.close();
  });

  testWidgets('otomatik taraf gönderirken düğme bekler', (t) async {
    final e = _Env(t);
    e.service.script.add(ClimateCommandOutcome.completed);
    final release = await e.lock.acquire(Duration.zero);
    await e.tap();
    expect(e.service.sent, isEmpty);
    await release!();
    await e.wait(const Duration(seconds: 1));
    expect(e.service.sent, hasLength(1));
    expect(e.lock.held, isFalse);
    await e.close();
  });
}
