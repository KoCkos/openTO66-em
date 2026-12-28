/// Klima testlerinin sahteleri.
library;

import 'package:opento66/src/climate/climate_engine.dart';
import 'package:opento66/src/climate/climate_model.dart';
import 'package:opento66/src/climate/climate_runner.dart';
import 'package:opento66/src/climate/climate_sessions.dart';
import 'package:opento66/src/climate/climate_store.dart';
import 'package:opento66/src/cloud/climate_grpc.dart';
import 'package:opento66/src/cloud/models.dart';
import 'package:opento66/src/notifications/notification_content.dart';

/// Sahte saat; mikrosaniyeli, dosyadaki yuvarlamayı da sınar.
class FakeClock {
  FakeClock([DateTime? start])
    : now = start ?? DateTime(2027, 1, 4, 7, 0, 0, 0, 123);

  DateTime now;

  DateTime call() => now;
  void advance(Duration d) => now = now.add(d);
}

/// Açıldıktan 15 dakika sonra kendiliğinden kapanan araç.
class FakeCar implements ClimateVehicle {
  FakeCar(this.clock);

  final FakeClock clock;

  DateTime? onUntil;
  bool unreadable = false;
  int? battery = 80;
  bool charging = false;
  String? driveStatus = 'Uykuda';
  Duration syncAge = Duration.zero;
  bool checkFails = false;

  /// Sıradaki gönderimlerin sonuçları; boşsa `completed`.
  final List<Object> outcomes = [];

  /// (zaman, aç/kapat, hedef).
  final List<(DateTime, bool, double)> sent = [];

  Future<void> Function()? onSend;

  bool get on => onUntil != null && clock.now.isBefore(onUntil!);

  @override
  Future<ClimateStatus> status() async {
    if (unreadable) throw const ClimateException('CLIMATE_TIMEOUT', 'x');
    return ClimateStatus(available: true, activate: on);
  }

  @override
  Future<VehicleCheck> check() async {
    if (checkFails) throw StateError('x');
    return VehicleCheck(
      battery: battery,
      charging: charging,
      status: driveStatus,
      syncedAt: clock.now.subtract(syncAge),
    );
  }

  @override
  Future<ClimateCommandOutcome> send(bool activate, double target) async {
    sent.add((clock.now, activate, target));
    await onSend?.call();
    final o = outcomes.isEmpty
        ? ClimateCommandOutcome.completed
        : outcomes.removeAt(0);
    if (o is! ClimateCommandOutcome) throw o;
    if (o == ClimateCommandOutcome.completed) {
      onUntil = activate ? clock.now.add(const Duration(minutes: 15)) : null;
    }
    return o;
  }

  @override
  Future<void> close() async {}
}

class FakePlatform implements ClimatePlatform {
  bool allowed = true;
  int requests = 0;
  ClimateData last = const ClimateData();
  int syncs = 0;

  @override
  Future<bool> canSchedule() async => allowed;

  @override
  Future<void> requestScheduling() async => requests++;

  @override
  Future<void> sync(ClimateData data) async {
    syncs++;
    last = data;
  }
}

/// Saat, araç, kayıt ve tek bir `runner`.
class Rig {
  Rig({DateTime? start}) : clock = FakeClock(start);

  final FakeClock clock;
  late final FakeCar car = FakeCar(clock);
  final MemoryClimateStore store = MemoryClimateStore(
    const ClimateData(vehicleKey: 'k'),
  );
  final MemoryClimateLock sendLock = MemoryClimateLock();
  final MemoryClimateLock tickLock = MemoryClimateLock();
  final FakePlatform platform = FakePlatform();
  final List<NotificationContent> notes = [];
  final List<String> logs = [];
  ClimateEnd? gone;
  bool unreachable = false;
  bool enabled = true;
  bool ios = false;
  DateTime? foregroundSince;
  ClimateDuration duration = ClimateDuration.h1;

  late final ClimateRunner runner = ClimateRunner(
    store: store,
    tickLock: tickLock,
    sendLock: sendLock,
    open: (key) async {
      if (gone case final end?) throw ClimateGone(end);
      return unreachable ? null : car;
    },
    platform: platform,
    notify: (c) async => notes.add(c),
    clock: clock.call,
    delay: (d) async => clock.advance(d),
    log: logs.add,
    foregroundSince: ios ? () => foregroundSince ?? DateTime(2000) : null,
    enabled: () => enabled,
    sendWait: const Duration(milliseconds: 20),
  );

  late final ClimateSessions sessions = ClimateSessions(
    store: store,
    platform: platform,
    readDuration: () => duration,
    writeDuration: (d) async => duration = d,
    clock: clock.call,
    log: logs.add,
  );

  ClimateSession? get session => store.data.session;

  /// Düğmeyle açılmış, kabul edilmiş oturum.
  Future<void> tap([ClimateDuration d = ClimateDuration.h1]) async {
    duration = d;
    final r = await sessions.begin('k', 22);
    await car.send(true, 22);
    if (r.id != null) await sessions.accept(r.id!);
  }

  /// Alarm saati geldikçe tur çalıştırır (en çok [until]'e kadar).
  Future<void> runFor(Duration total) async {
    final until = clock.now.add(total);
    for (var i = 0; i < 500; i++) {
      final times = [
        ?session?.nextAt,
        for (final p in store.data.armed) p.nextAt!,
      ]..sort();
      if (times.isEmpty || times.first.isAfter(until)) break;
      if (times.first.isAfter(clock.now)) clock.now = times.first;
      await runner.tick();
    }
    if (until.isAfter(clock.now)) clock.now = until;
  }

  /// Başlangıçtan beri dakika cinsinden komutlar: `+` aç, `-` kapat.
  List<String> commands(DateTime start) => [
    for (final (at, on, _) in car.sent)
      '${on ? '+' : '-'}${(at.difference(start).inSeconds / 60).toStringAsFixed(1)}',
  ];
}
