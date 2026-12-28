// Klima kumandasının uykudaki araç akışı: sahte servis ve sahte saatle.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/cloud/climate_grpc.dart';
import 'package:opento66/src/cloud/climate_service.dart';
import 'package:opento66/src/cloud/cloud_providers.dart';
import 'package:opento66/src/cloud/models.dart';
import 'package:opento66/src/cloud/vin_service.dart';
import 'package:opento66/src/ui/climate_control.dart';
import 'package:opento66/src/ui/ui_providers.dart';

const _done = ClimateCommandOutcome.completed;
const _silent = ClimateCommandOutcome.noAnswer;
const _no = ClimateCommandOutcome.failed;

// Sahte saatle aynı an: araç uyanık görünür.
const _fresh = VehicleSummary(
  vehicleKey: 'k',
  name: 'Test',
  lastSyncAt: '2026-01-01T10:00:00',
);

const _off = ClimateStatus(available: true, activate: false, temperatureC: 21);
const _on = ClimateStatus(available: true, activate: true, temperatureC: 21);

class _Fake implements ClimateService {
  final sent = <(String, bool, double)>[];

  /// Sıradaki gönderimlerin yanıtı; boşsa gönderim [open] içinde bekler.
  final script = <Object>[];
  final open = <Completer<ClimateCommandOutcome>>[];
  ClimateStatus status = const ClimateStatus(available: false);

  int statusReads = 0;

  @override
  Future<ClimateStatus> fetchStatus(String vin) async {
    statusReads++;
    return status;
  }

  @override
  Future<ClimateCommandOutcome> sendCommand(
    String vin,
    bool activate,
    double tempC,
  ) async {
    sent.add((vin, activate, tempC));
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
  _Env(this.t, {VehicleSummary? summary}) {
    container = ProviderContainer(
      overrides: [
        selectedVehicleProvider.overrideWith(
          (ref) => VinEntry(vin: 'TESTVIN0000000001'),
        ),
        climateServiceProvider.overrideWithValue(fake),
        climateClockProvider.overrideWithValue(() => now),
        vehicleSummaryProvider.overrideWith((ref) async {
          summaryReads++;
          return summary!;
        }),
      ],
    );
    container.listen(climateControlProvider, (_, next) {
      if (next.noticeId != _noticeId && next.notice != null) {
        notices.add(next.notice!);
      }
      _noticeId = next.noticeId;
    });
    if (summary != null) container.listen(vehicleSummaryProvider, (_, _) {});
  }

  final WidgetTester t;
  final fake = _Fake();
  final notices = <String>[];
  int _noticeId = 0;
  int summaryReads = 0;
  DateTime now = DateTime(2026, 1, 1, 10);
  late final ProviderContainer container;

  ClimateControlController get control =>
      container.read(climateControlProvider.notifier);
  ClimateControlState get state => container.read(climateControlProvider);

  Future<void> wait(Duration d) async {
    now = now.add(d);
    await t.pump(d);
    await t.pump();
  }

  /// Aracın ilk durumu okunur.
  Future<void> start() async {
    control.onResumed();
    await t.pump();
    await t.pump();
    expect(state.reported, fake.status.activate);
  }

  Future<void> retry() => wait(ClimateControlController.retryDelay);

  Future<void> tap() async {
    unawaited(control.toggle());
    await t.pump();
  }
}

void _scenario(
  String name,
  Future<void> Function(_Env e) body, {
  VehicleSummary? summary,
}) {
  testWidgets(name, (t) async {
    final e = _Env(t, summary: summary);
    await t.pump();
    await body(e);
    e.container.dispose();
  });
}

void main() {
  _scenario('uyanık araç: tek gönderim', (e) async {
    e.fake.script.add(_done);
    await e.tap();
    expect(e.fake.sent, hasLength(1));
    expect(e.state.sending, isFalse);
    expect(e.state.requested, isTrue);
    expect(e.notices, ['Klima 21° için açılıyor.']);
  });

  _scenario('sonuç gecikirse uyandırma aşaması başlar', (e) async {
    await e.tap();
    expect(e.state.label, 'Gönderiliyor…');
    expect(e.state.canTap, isFalse);
    await e.wait(ClimateControlController.wakeAfter);
    expect(e.state.label, 'Araç uyandırılıyor…');
    expect(e.state.canTap, isTrue);
    e.fake.open.single.complete(_done);
    await e.t.pump();
    expect(e.state.waking, isFalse);
    expect(e.notices.first, ClimateControlController.wakingNotice);
  });

  _scenario(
    'eski araç verisinde hemen uyandırma yazısı',
    (e) async {
      await e.tap();
      expect(e.state.waking, isTrue);
      e.fake.open.single.complete(_done);
      await e.t.pump();
      expect(e.state.requested, isTrue);
    },
    summary: const VehicleSummary(
      vehicleKey: 'k',
      name: 'Test',
      lastSyncAt: '2025-12-31T10:00:00',
    ),
  );

  _scenario('yanıtsız, sonra COMPLETED: tek dokunuş iki gönderim', (e) async {
    e.fake.script.addAll([_silent, _done]);
    await e.tap();
    expect(e.state.waking, isTrue);
    expect(e.fake.sent, hasLength(1));
    await e.retry();
    expect(e.fake.sent, hasLength(2));
    expect(e.state.requested, isTrue);
    expect(e.state.sending, isFalse);
  });

  _scenario('araç istenen durumu bildiriyorsa yeniden gönderilmez', (e) async {
    e.fake.status = const ClimateStatus(
      available: true,
      activate: true,
      temperatureC: 21,
    );
    // Durum baştan okunduğu için düğme "kapat" olur; saatten "aç" istenir.
    e.fake.script.add(_silent);
    unawaited(e.control.request(on: true, target: 21));
    await e.t.pump();
    await e.retry();
    expect(e.fake.sent, hasLength(1));
    expect(e.state.sending, isFalse);
    expect(e.state.reported, isTrue);
  });

  _scenario('komut yanıt beklerken klima açılırsa hemen görülür', (e) async {
    e.fake.status = _off;
    await e.start();
    await e.tap();
    await e.wait(ClimateControlController.wakeAfter);
    expect(e.state.waking, isTrue);
    e.fake.status = _on;
    await e.wait(ClimateControlController.wakePoll);
    expect(e.state.label, 'Açık');
    expect(e.state.canTap, isTrue);
    expect(e.notices.last, 'Klima açıldı.');
    // Akış sonradan yanıtsız kapansa da yeni komut ve hata çıkmaz.
    e.fake.open.single.complete(_silent);
    await e.t.pump();
    await e.wait(const Duration(minutes: 6));
    expect(e.fake.sent, hasLength(1));
    expect(e.state.label, 'Açık');
    expect(e.state.failureId, 0);
    expect(e.notices.last, 'Klima açıldı.');
  });

  _scenario('açıldığı görülünce verilen kapat, önceki akışı bekler', (e) async {
    e.fake.status = _off;
    await e.start();
    await e.tap();
    e.fake.status = _on;
    await e.wait(ClimateControlController.wakePoll);
    await e.tap();
    expect(e.fake.sent, hasLength(1));
    expect(e.state.sending, isTrue);
    e.fake.script.add(_done);
    e.fake.open.single.complete(_silent);
    await e.t.pump();
    await e.t.pump();
    expect(e.fake.sent, hasLength(2));
    expect(e.fake.sent.last.$2, isFalse);
    expect(e.state.requested, isFalse);
  });

  _scenario('denemeler bittikten sonra açılan klima görülür', (e) async {
    e.fake.status = _off;
    await e.start();
    e.fake.script.addAll([_silent, _silent, _silent]);
    await e.tap();
    await e.retry();
    await e.retry();
    await e.retry();
    expect(e.notices.last, ClimateControlController.unreachableNotice);
    expect(e.state.label, 'Kapalı');
    await e.wait(const Duration(minutes: 1));
    e.fake.status = _on;
    await e.wait(ClimateControlController.wakePoll);
    expect(e.state.label, 'Açık');
    expect(e.notices.last, 'Klima açıldı.');
    final reads = e.fake.statusReads;
    await e.wait(const Duration(minutes: 1));
    expect(e.fake.statusReads, reads);
    expect(e.fake.sent, hasLength(3));
  });

  _scenario('takip 5 dakika sonra biter', (e) async {
    e.fake.status = _off;
    await e.start();
    e.fake.script.addAll([_silent, _silent, _silent]);
    await e.tap();
    await e.retry();
    await e.retry();
    await e.retry();
    for (var i = 0; i < 24; i++) {
      await e.wait(ClimateControlController.wakePoll);
    }
    final reads = e.fake.statusReads;
    expect(reads, greaterThan(18));
    await e.wait(const Duration(minutes: 2));
    expect(e.fake.statusReads, reads);
    expect(e.fake.sent, hasLength(3));
  });

  _scenario('durdurduktan sonra uygulanan komut görülür', (e) async {
    e.fake.status = _off;
    await e.start();
    e.fake.script.add(_silent);
    await e.tap();
    // Veri taze; yanıtsızlık uyandırmayı başlattı.
    await e.wait(ClimateControlController.doubleTapGuard);
    await e.tap();
    expect(e.notices.last, ClimateControlController.stoppedNotice);
    e.fake.status = _on;
    await e.wait(ClimateControlController.wakePoll);
    expect(e.state.label, 'Açık');
    expect(e.notices.last, 'Klima açıldı.');
    expect(e.fake.sent, hasLength(1));
  });

  _scenario('araç eski hedefi bildirirken yeni hedef uygulanmış sayılmaz', (
    e,
  ) async {
    e.fake.status = _on;
    await e.start();
    e.control.setTarget(24);
    await e.wait(ClimateControlController.applyDelay);
    expect(e.fake.sent, hasLength(1));
    await e.wait(ClimateControlController.wakePoll);
    expect(e.state.sending, isTrue);
    e.fake.status = const ClimateStatus(
      available: true,
      activate: true,
      temperatureC: 24,
    );
    await e.wait(ClimateControlController.wakePoll);
    expect(e.state.sending, isFalse);
    e.fake.open.single.complete(_silent);
    await e.t.pump();
    expect(e.fake.sent, hasLength(1));
  });

  _scenario('önceden beri bildirilen durum kanıt sayılmaz', (e) async {
    e.fake.status = _on;
    await e.start();
    unawaited(e.control.request(on: true, target: 21));
    await e.t.pump();
    await e.wait(ClimateControlController.wakePoll);
    expect(e.state.sending, isTrue);
    e.fake.open.single.complete(_done);
    await e.t.pump();
    expect(e.state.sending, isFalse);
  });

  _scenario('kabul edilen komut 5 dakikada görünmezse söylenir', (e) async {
    e.fake.status = _off;
    await e.start();
    e.fake.script.add(_done);
    await e.tap();
    expect(e.state.label, 'Açılıyor…');
    await e.wait(ClimateControlController.requestTimeout);
    await e.t.pump();
    expect(e.state.label, 'Kapalı');
    expect(e.notices.last, ClimateControlController.unconfirmedNotice);
  });

  _scenario('süre dolarken okunan durum açıksa uyarı çıkmaz', (e) async {
    e.fake.status = _off;
    await e.start();
    e.fake.script.add(_done);
    await e.tap();
    await e.wait(const Duration(seconds: 280));
    e.fake.status = _on;
    await e.wait(const Duration(seconds: 20));
    await e.t.pump();
    expect(e.state.label, 'Açık');
    expect(
      e.notices,
      isNot(contains(ClimateControlController.unconfirmedNotice)),
    );
  });

  _scenario('uygulamaya dönünce klima yeniden okunur', (e) async {
    e.fake.status = _off;
    await e.start();
    e.fake.status = _on;
    e.control.onResumed();
    await e.wait(const Duration(seconds: 1));
    expect(e.state.label, 'Açık');
  });

  _scenario('en çok üç gönderim, sonra ulaşılamadı', (e) async {
    e.fake.script.addAll([_silent, _silent, _silent]);
    await e.tap();
    await e.retry();
    await e.retry();
    await e.retry();
    expect(e.fake.sent, hasLength(3));
    expect(e.state.sending, isFalse);
    expect(e.state.failureId, 1);
    expect(e.notices.last, ClimateControlController.unreachableNotice);
  });

  _scenario('askıdan geç dönülürse yeni gönderim başlamaz', (e) async {
    e.fake.script.add(_silent);
    await e.tap();
    e.now = e.now.add(const Duration(minutes: 10));
    await e.retry();
    expect(e.fake.sent, hasLength(1));
    expect(e.notices.last, ClimateControlController.unreachableNotice);
  });

  _scenario('beklerken kullanıcı durdurur', (e) async {
    e.fake.script.add(_silent);
    await e.tap();
    await e.wait(ClimateControlController.doubleTapGuard);
    await e.tap();
    expect(e.state.sending, isFalse);
    expect(e.state.waking, isFalse);
    expect(e.notices.last, ClimateControlController.stoppedNotice);
    await e.retry();
    expect(e.fake.sent, hasLength(1));
  });

  _scenario('çift dokunuş uyandırmayı durdurmaz', (e) async {
    e.fake.script.addAll([_silent, _done]);
    await e.tap();
    await e.tap();
    expect(e.state.waking, isTrue);
    await e.retry();
    expect(e.fake.sent, hasLength(2));
    expect(e.state.requested, isTrue);
  });

  _scenario('uyandırırken araç verisi yeniden okunur, bitince durur', (
    e,
  ) async {
    await e.tap();
    await e.wait(ClimateControlController.wakeAfter);
    final before = e.summaryReads;
    await e.wait(ClimateControlController.wakePoll);
    expect(e.summaryReads, before + 1);
    e.fake.open.single.complete(_done);
    await e.t.pump();
    await e.wait(ClimateControlController.wakePoll * 3);
    expect(e.summaryReads, before + 1);
    expect(e.fake.sent, hasLength(1));
  }, summary: _fresh);

  _scenario('yoldaki komut varken durdurma: ikinci komut gitmez', (e) async {
    await e.tap();
    await e.wait(ClimateControlController.wakeAfter);
    await e.wait(ClimateControlController.doubleTapGuard);
    await e.tap();
    expect(e.state.sending, isTrue);
    expect(e.state.canTap, isFalse);
    await e.tap();
    e.fake.open.single.complete(_silent);
    await e.t.pump();
    await e.retry();
    expect(e.fake.sent, hasLength(1));
    expect(e.state.sending, isFalse);
    expect(e.state.failureId, 0);
  });

  _scenario('yakın zamanda yanıtlanan komuttan sonra FAILED yinelenmez', (
    e,
  ) async {
    e.fake.script.addAll([_done, _no]);
    await e.tap();
    await e.wait(const Duration(minutes: 2));
    await e.tap();
    await e.retry();
    expect(e.fake.sent, hasLength(2));
    expect(e.notices.last, ClimateControlController.rejectedNotice);
  });

  _scenario('uyanıkken gelen FAILED yinelenmez', (e) async {
    e.fake.script.add(_no);
    await e.tap();
    await e.retry();
    expect(e.fake.sent, hasLength(1));
    expect(e.notices, [ClimateControlController.rejectedNotice]);
  });

  _scenario('uyandırırken FAILED yalnızca bir kez yinelenir', (e) async {
    await e.tap();
    await e.wait(ClimateControlController.wakeAfter);
    e.fake.script.add(_no);
    e.fake.open.single.complete(_no);
    await e.t.pump();
    await e.retry();
    await e.retry();
    expect(e.fake.sent, hasLength(2));
    expect(e.notices.last, ClimateControlController.rejectedNotice);
  });

  _scenario('internet yoksa yineleme yok', (e) async {
    e.fake.script.add(const ClimateConnectException());
    await e.tap();
    await e.retry();
    expect(e.fake.sent, hasLength(1));
    expect(e.state.sending, isFalse);
    expect(e.notices.single, contains('bağlanılamadı'));
  });

  _scenario('yeniden denemede bağlantı koparsa kalan hak kullanılır', (
    e,
  ) async {
    e.fake.script.addAll([_silent, const ClimateConnectException(), _done]);
    await e.tap();
    await e.retry();
    await e.retry();
    expect(e.fake.sent, hasLength(3));
    expect(e.state.requested, isTrue);
  });

  _scenario('yeniden gönderimde en son hedef kullanılır', (e) async {
    e.fake.script.addAll([_silent, _done]);
    await e.tap();
    e.control.setTarget(25);
    await e.retry();
    expect(e.fake.sent.map((s) => s.$3), [21, 25]);
    await e.wait(ClimateControlController.applyDelay);
    expect(e.fake.sent, hasLength(2));
  });

  _scenario('araç değişince bir daha gönderilmez', (e) async {
    e.fake.script.add(_silent);
    await e.tap();
    e.container.read(selectedVehicleProvider.notifier).state = VinEntry(
      vin: 'TESTVIN0000000002',
    );
    await e.t.pump();
    expect(e.state.sending, isFalse);
    await e.retry();
    expect(e.fake.sent, hasLength(1));
  });

  _scenario('saate yanıt uyandırma başlayınca gider', (e) async {
    bool? reply;
    unawaited(e.control.request(on: true, target: 23).then((ok) => reply = ok));
    await e.t.pump();
    expect(reply, isNull);
    await e.wait(ClimateControlController.wakeAfter);
    expect(reply, isTrue);
    expect(e.state.sending, isTrue);
    e.fake.open.single.complete(_done);
    await e.t.pump();
  });
}
