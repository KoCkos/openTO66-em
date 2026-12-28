import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/climate/climate_model.dart';
import 'package:opento66/src/climate/climate_store.dart';
import 'package:opento66/src/diag/diag_log.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('klima'));
  tearDown(() => dir.deleteSync(recursive: true));

  FileClimateStore store([List<String>? logs]) =>
      FileClimateStore(() async => dir, log: logs?.add);

  FileClimateLock lock() => FileClimateLock(
    () async => dir,
    'send',
    staleAfter: const Duration(milliseconds: 600),
    beat: const Duration(milliseconds: 100),
    poll: const Duration(milliseconds: 20),
  );

  final session = ClimateSession(
    id: '1',
    vehicleKey: 'k',
    target: 22,
    duration: ClimateDuration.h2,
    startedAt: DateTime(2027, 1, 4, 7),
    lastSentAt: DateTime(2027, 1, 4, 7),
    nextAt: DateTime(2027, 1, 4, 7, 16),
    onSeen: true,
    announce: true,
    failures: 2,
  );

  test('yazılan her izolatta aynı okunur; geçici dosya kalmaz', () async {
    await store().update(
      (d) => d
          .withVehicle('k')
          .withSession(session)
          .withLastOn(session.lastSentAt)
          .withPlans([
            const ClimatePlan(
              slot: 2,
              vehicleKey: 'k',
              hour: 7,
              minute: 30,
              days: {1, 5},
              label: 'İş',
            ),
          ]),
    );
    final d = await store().read();
    expect(d.session!.toJson(), session.toJson());
    expect(d.plans.single.days, {1, 5});
    expect(d.lastOnAt, session.lastSentAt);
    expect(dir.listSync().map((e) => e.uri.pathSegments.last), ['state.json']);
  });

  test('aynı anda yazanlar birbirini ezmez', () async {
    await Future.wait([
      for (var i = 0; i < 8; i++)
        store().update(
          (d) => d.withPlans([
            ...d.plans,
            ClimatePlan(slot: i, vehicleKey: 'k', hour: 1, minute: 0),
          ]),
        ),
    ]);
    expect((await store().read()).plans, hasLength(8));
  });

  test('bozuk ya da eksik kayıt boş sayılır', () async {
    for (final text in [
      '{',
      '[]',
      '{"version":9}',
      '{"version":1,"session":{"id":"1"},"plans":[{"slot":99}]}',
    ]) {
      File('${dir.path}/state.json').writeAsStringSync(text);
      final logs = <String>[];
      final d = await store(logs).read();
      expect(d.session, isNull, reason: text);
      expect(d.plans, isEmpty, reason: text);
    }
  });

  test('kilit: ikinci alan bekler; sahibi yaşadıkça kırılmaz', () async {
    final release = (await lock().acquire(Duration.zero))!;
    expect(await lock().acquire(const Duration(milliseconds: 1500)), isNull);
    await release();
    final next = await lock().acquire(Duration.zero);
    expect(next, isNotNull);
    await next!();
  });

  test('öldürülen uygulamadan kalan kilit kırılır', () async {
    File('${dir.path}/send.lock').writeAsStringSync('999:4');
    final release = await lock().acquire(const Duration(seconds: 3));
    expect(release, isNotNull);
    await release!();
    expect(File('${dir.path}/send.lock').existsSync(), isFalse);
  });

  test('bellek kilidi', () async {
    final l = MemoryClimateLock();
    final release = (await l.acquire(Duration.zero))!;
    expect(await l.acquire(const Duration(milliseconds: 10)), isNull);
    await release();
    expect(l.held, isFalse);
  });

  test(
    'arka plan günlükleri birbirini ezmez, dışa aktarımda birleşir',
    () async {
      final main = DiagLog(clock: () => DateTime(2027, 1, 4, 7, 2));
      await main.attach(dir);
      main.add('UYGULAMA', 'açıldı');
      for (final minute in [1, 3]) {
        final other = DiagLog(clock: () => DateTime(2027, 1, 4, 7, minute));
        await other.attachBackground(dir);
        other.add('KLİMA PLAN', 'satır $minute');
      }
      await main.flush();
      final text = main.export(
        environment: const [],
        background: await main.readBackground(),
      );
      expect(text, contains('Satır: 3'));
      expect(text.indexOf('satır 1'), lessThan(text.indexOf('açıldı')));
      expect(text.indexOf('açıldı'), lessThan(text.indexOf('satır 3')));
      await main.clear();
      expect(await main.readBackground(), isEmpty);
    },
  );
}
