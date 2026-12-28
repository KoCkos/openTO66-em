/// Ekransız sürdürme: zamanı gelen planı ve oturumu işler.
///
/// Eklenti kullanmaz; araç, alarm ve bildirim dışarıdan verilir. Kendiliğinden
/// gönderilen tek komut klimadır ve yalnızca kullanıcının kurduğu oturum ya da
/// plan için.
library;

import 'dart:async';

import '../cloud/api_client.dart';
import '../cloud/climate_grpc.dart';
import '../cloud/models.dart';
import '../cloud/unit_convert.dart';
import '../notifications/notification_content.dart';
import 'climate_engine.dart';
import 'climate_model.dart';
import 'climate_store.dart';

/// Gönderimden önce bakılan araç verisi.
class VehicleCheck {
  const VehicleCheck({
    this.battery,
    this.charging = false,
    this.status,
    this.syncedAt,
  });

  final int? battery;
  final bool charging;

  /// [friendlyVehicleStatus] çıktısı.
  final String? status;
  final DateTime? syncedAt;
}

/// Oturumun aracı; komut yalnızca klimadır.
abstract class ClimateVehicle {
  Future<ClimateStatus> status();
  Future<VehicleCheck> check();
  Future<ClimateCommandOutcome> send(bool activate, double target);
  Future<void> close();
}

/// Oturum sürdürülemez (çıkış yapılmış, araç yok, bayrak kapalı).
class ClimateGone implements Exception {
  const ClimateGone(this.end);

  final ClimateEnd end;
}

/// Araca erişim; geçici sorunda `null`, kalıcıysa [ClimateGone].
typedef ClimateOpener = Future<ClimateVehicle?> Function(String vehicleKey);

/// Alarmlar ve kalıcı bildirim.
abstract class ClimatePlatform {
  /// Zamanında uyandırılabilir miyiz (alarm izni).
  Future<bool> canSchedule();

  Future<void> requestScheduling();

  /// Alarmları ve kalıcı bildirimi [data]'ya eşitler; yinelenebilir.
  Future<void> sync(ClimateData data);
}

Set<String> _names(List<String> states) => {
  for (final s in states) friendlyVehicleStatus('VehStat_$s')!,
};

/// Araç sürülüyor.
final Set<String> _driving = _names(const ['Driving', 'PreDriving']);

/// Araç açık: biri içindedir ya da uzaktan klima çalışıyordur.
final Set<String> _awakeOn = _names(const ['On', 'Ready']);

/// Bundan eski veride "araçta biri var" sayılmaz.
const Duration kClimateFreshData = Duration(minutes: 10);

/// Otomatik komuttan önceki durdurma koşulları. Düşük batarya eski veride de
/// durdurur; araç durumu yalnızca taze veride. Uzaktan klima çalışırken araç
/// kendini açık bildirebilir: "açık" yalnızca [climateIdle] ise (planın ilk
/// açılışı) birinin araçta olduğunu gösterir, sürüş her zaman.
ClimateEnd? blockedBy(
  VehicleCheck c,
  DateTime now, {
  required bool activate,
  required bool climateIdle,
}) {
  final at = c.syncedAt;
  if (at != null && now.difference(at) <= kClimateFreshData) {
    if (_driving.contains(c.status)) return ClimateEnd.inUse;
    if (activate && climateIdle && _awakeOn.contains(c.status)) {
      return ClimateEnd.inUse;
    }
  }
  final battery = c.battery;
  if (activate && battery != null && battery < 20 && !c.charging) {
    return ClimateEnd.lowBattery;
  }
  return null;
}

enum _Sent { ok, failed, noAnswer, connect, dropped, blocked, error }

class ClimateRunner {
  ClimateRunner({
    required this.store,
    required this.tickLock,
    required this.sendLock,
    required this.open,
    required this.platform,
    required this.notify,
    this.clock = DateTime.now,
    this.delay = _delay,
    this.log = _silent,
    this.foregroundSince,
    this.enabled = _always,
    this.sendWait = const Duration(seconds: 90),
  });

  final ClimateStore store;

  /// İki otomatik tur aynı anda çalışmaz.
  final ClimateLock tickLock;

  /// Düğme ile otomatik taraf aynı anda komut göndermez.
  final ClimateLock sendLock;
  final ClimateOpener open;
  final ClimatePlatform platform;
  final Future<void> Function(NotificationContent content) notify;
  final DateTime Function() clock;
  final Future<void> Function(Duration d) delay;
  final void Function(String line) log;
  final DateTime Function()? foregroundSince;

  /// `climateCommand` özellik bayrağı.
  final bool Function() enabled;
  final Duration sendWait;

  static Future<void> _delay(Duration d) => Future<void>.delayed(d);
  static void _silent(String line) {}
  static bool _always() => true;

  Future<void> tick({Duration wait = const Duration(seconds: 90)}) async {
    final release = await tickLock.acquire(wait);
    if (release == null) {
      log('başka bir tur sürüyor, atlandı');
      return;
    }
    try {
      PlanResult? plans;
      await store.update((d) {
        plans = runPlans(d, clock(), foregroundSince: foregroundSince?.call());
        return plans!.data;
      });
      for (final (plan, why) in plans!.skipped) {
        log('plan ${plan.slot} atlandı: ${why.text}');
        await _notify(climatePlanSkipped(plan.slot, why.text));
      }
      if (plans!.started case final p?) log('plan ${p.slot} zamanı geldi');
      await _session();
    } on Object catch (e) {
      log('tur yarım kaldı: ${e.runtimeType}');
    } finally {
      // Bakış zamanı geçmişte kalırsa alarm art arda çalardı.
      try {
        await store.update((d) {
          final s = d.session;
          if (s == null || s.nextAt.isAfter(clock())) return d;
          return d.withSession(
            s.copyWith(nextAt: clock().add(ClimateLimits.closeEvery)),
          );
        });
      } on Object catch (e) {
        log('kayıt güncellenemedi: ${e.runtimeType}');
      }
      try {
        final data = await store.read();
        final next = [
          ?data.session?.nextAt,
          for (final p in data.armed) p.nextAt!,
        ]..sort();
        log(
          next.isEmpty
              ? 'tur bitti, bekleyen iş yok'
              : 'tur bitti, sıradaki uyanma ${clockText(next.first)}',
        );
        await platform.sync(data);
      } on Object catch (e) {
        log('alarm kurulamadı: ${e.runtimeType}');
      }
      await release();
    }
  }

  Future<void> _session() async {
    final data = await store.read();
    final s = data.session;
    if (s == null) return;
    if (data.vehicleKey != s.vehicleKey) return _end(s, ClimateEnd.cancelled);
    if (!enabled()) return _end(s, ClimateEnd.disabled);

    ClimateVehicle? car;
    try {
      var step = decide(s, clock(), foregroundSince: foregroundSince?.call());
      if (step.action == ClimateAction.read) {
        try {
          car = await open(s.vehicleKey);
        } on ClimateGone catch (e) {
          return await _end(s, e.end);
        }
        final state = await _carState(car);
        step = decide(
          s,
          clock(),
          car: state,
          foregroundSince: foregroundSince?.call(),
        );
      }
      final next = step.session;
      log(
        'karar: ${step.action.name} (${step.why})'
        '${step.action == ClimateAction.wait ? ', sonraki ${clockText(next.nextAt)}' : ''}',
      );
      switch (step.action) {
        case ClimateAction.wait:
          await _change(s, (cur) => _merge(cur, next));
        case ClimateAction.finish:
          await _end(s, step.end!);
        case ClimateAction.start || ClimateAction.stop:
          final activate = step.action == ClimateAction.start;
          // Yeniden açma kararı kaydedilir; gönderilemezse yeniden denenir.
          final ready = await _change(s, (cur) => _merge(cur, next));
          if (ready == null) return;
          if (car == null) {
            await _failedRound(ready, activate);
          } else {
            await _send(ready, car, activate);
          }
        case ClimateAction.read:
          break;
      }
    } finally {
      await car?.close();
    }
  }

  ClimateSession _merge(ClimateSession cur, ClimateSession next) =>
      cur.copyWith(
        phase: next.phase,
        nextAt: next.nextAt,
        lastSentAt: next.lastSentAt,
        onSeen: cur.onSeen || next.onSeen,
        failures: next.failures,
      );

  Future<CarClimate> _carState(ClimateVehicle? car) async {
    if (car == null) return CarClimate.unknown;
    try {
      final s = await car.status();
      if (!s.available || s.activate == null) return CarClimate.unknown;
      return s.activate! ? CarClimate.on : CarClimate.off;
    } on Object catch (e) {
      log('durum okunamadı: ${e.runtimeType}');
      return CarClimate.unknown;
    }
  }

  /// Kayıttaki oturum hâlâ [seen] ise değiştirir. Kullanıcı bu arada bitirdiyse
  /// ya da yeni komut gönderdiyse `null`.
  Future<ClimateSession?> _change(
    ClimateSession seen,
    ClimateSession Function(ClimateSession cur) change,
  ) async {
    ClimateSession? result;
    await store.update((d) {
      final cur = d.session;
      if (cur == null ||
          cur.id != seen.id ||
          // Dosyada milisaniye tutulur.
          cur.lastSentAt.millisecondsSinceEpoch !=
              seen.lastSentAt.millisecondsSinceEpoch ||
          d.vehicleKey != seen.vehicleKey) {
        return d;
      }
      return d.withSession(result = change(cur));
    });
    return result;
  }

  Future<void> _end(ClimateSession s, ClimateEnd end) async {
    var removed = false;
    await store.update((d) {
      if (d.session?.id != s.id) return d;
      removed = true;
      return d.withSession(null);
    });
    if (!removed) return;
    log('oturum bitti: ${end.text}');
    if (s.announce) {
      await _notify(climatePlanSkipped(null, end.text));
    } else if (end == ClimateEnd.lowBattery ||
        end == ClimateEnd.inUse ||
        end == ClimateEnd.failed ||
        end == ClimateEnd.offFailed) {
      await _notify(climateEnded(end.text));
    }
  }

  Future<void> _notify(NotificationContent c) async {
    try {
      await notify(c);
    } on Object catch (e) {
      log('bildirim gösterilemedi: ${e.runtimeType}');
    }
  }

  /// Bir tur: düğmedeki gibi en çok 3 gönderim, 4 dakika içinde.
  Future<void> _send(
    ClimateSession s,
    ClimateVehicle car,
    bool activate,
  ) async {
    final release = await sendLock.acquire(sendWait);
    if (release == null) {
      log('başka bir klima komutu sürüyor, sonra bakılacak');
      await _change(
        s,
        (cur) => cur.copyWith(nextAt: clock().add(ClimateLimits.closeEvery)),
      );
      return;
    }
    var sent = s;
    var result = _Sent.noAnswer;
    ClimateEnd? end;
    var seen = false;
    final climateIdle = s.planAt != null && s.stopMayComeAt == null;
    try {
      final started = clock();
      var sends = 0;
      while (sends < ClimateLimits.maxSends) {
        if (sends > 0 &&
            clock().difference(started) >= ClimateLimits.sendWindow) {
          break;
        }
        try {
          final check = await car.check();
          final at = check.syncedAt;
          if (at == null || clock().difference(at) > kClimateFreshData) {
            log('araç verisi eski (araç uyuyor olabilir)');
          }
          if (check.battery == null) log('batarya bilinmiyor');
          log('araç durumu: ${check.status ?? 'bilinmiyor'}');
          end = blockedBy(
            check,
            clock(),
            activate: activate,
            climateIdle: climateIdle && sends == 0,
          );
        } on Object catch (e) {
          log('araç özeti okunamadı: ${e.runtimeType}');
        }
        if (end != null) {
          result = _Sent.blocked;
          break;
        }
        sends++;
        // Komuttan ÖNCE "gönderildi" yazılır: uygulama ölürse aynı komut
        // hemen yinelenmez.
        final now = clock();
        final marked = await _change(
          sent,
          (cur) => activate
              ? cur.copyWith(
                  phase: ClimatePhase.watch,
                  lastSentAt: now,
                  nextAt: now.add(ClimateLimits.firstCheck),
                  onSeen: false,
                  clearPlanAt: true,
                  // Turun ilk gönderiminden sayılır; daha önceki bir komutun
                  // süresi hâlâ dolmadıysa o geçerlidir.
                  stopMayComeAt: cur.stopMayComeAt?.isAfter(now) ?? false
                      ? cur.stopMayComeAt
                      : stopFrom(now),
                )
              : cur.copyWith(
                  phase: ClimatePhase.stop,
                  nextAt: now.add(ClimateLimits.roundDelay),
                  failures: cur.phase == ClimatePhase.stop ? cur.failures : 0,
                ),
        );
        if (marked == null) {
          result = _Sent.dropped;
          break;
        }
        sent = marked;
        if (activate) {
          // Kullanıcı bu arada kapattıysa yazılmaz.
          await store.update(
            (d) => d.session?.id == sent.id ? d.withLastOn(now) : d,
          );
        }
        log('${activate ? 'açma' : 'kapatma'} gönderimi $sends');
        try {
          final outcome = await car.send(activate, sent.target);
          if (outcome == ClimateCommandOutcome.completed ||
              outcome == ClimateCommandOutcome.accepted) {
            result = _Sent.ok;
            break;
          }
          if (outcome == ClimateCommandOutcome.failed) {
            result = _Sent.failed;
            break;
          }
          result = _Sent.noAnswer;
          if (await _carState(car) ==
              (activate ? CarClimate.on : CarClimate.off)) {
            result = _Sent.ok;
            seen = true;
            break;
          }
        } on ClimateConnectException {
          log('iklim servisine bağlanılamadı');
          if (sends == 1) {
            result = _Sent.connect;
            break;
          }
        } on ApiAuthException {
          result = _Sent.error;
          end = ClimateEnd.noSession;
          break;
        } on StateError {
          result = _Sent.error;
          end = ClimateEnd.disabled;
          break;
        } on Object catch (e) {
          log('komut gönderilemedi: ${e.runtimeType}');
          result = _Sent.failed;
          break;
        }
        if (sends < ClimateLimits.maxSends) {
          await delay(ClimateLimits.retryDelay);
          // Kullanıcı bu arada bitirdiyse yinelenmez.
          if ((await store.read()).session?.id != s.id) {
            result = _Sent.dropped;
            break;
          }
        }
      }
    } finally {
      await release();
    }
    log('tur sonucu: ${result.name}');

    switch (result) {
      case _Sent.dropped:
        return;
      case _Sent.blocked || _Sent.error:
        return _end(sent, end!);
      case _Sent.ok:
        if (!activate) return _end(sent, ClimateEnd.done);
        await _started(s, sent, seen: seen);
      case _Sent.failed || _Sent.noAnswer || _Sent.connect:
        // Araç reddetse de klima açık olabilir (bekleme süresi).
        if (activate &&
            result != _Sent.connect &&
            await _carState(car) == CarClimate.on) {
          // Reddedilen komut süreyi yenilemez: önceki komuttan sayılır.
          final old = result == _Sent.failed ? sent.stopMayComeAt : null;
          await _started(
            s,
            sent,
            seen: true,
            since: old?.subtract(ClimateLimits.carStops),
          );
        } else {
          await _failedRound(sent, activate);
        }
    }
  }

  Future<void> _started(
    ClimateSession before,
    ClimateSession sent, {
    required bool seen,
    DateTime? since,
  }) async {
    if (before.announce) await _notify(climatePlanStarted(sent.target));
    // 15 dakikalık planda sürdürülecek bir şey yok.
    if (!sent.duration.extended) {
      return _end(sent.copyWith(announce: false), ClimateEnd.done);
    }
    await _change(
      sent,
      (cur) => accepted(
        cur,
        since ?? clock(),
      ).copyWith(onSeen: seen, announce: false),
    );
  }

  Future<void> _failedRound(ClimateSession s, bool activate) async {
    final failures = s.failures + 1;
    if (failures >= ClimateLimits.maxRounds) {
      return _end(s, activate ? ClimateEnd.failed : ClimateEnd.offFailed);
    }
    log('sonuçsuz tur $failures, 3 dakika sonra yeniden');
    await _change(
      s,
      (cur) => cur.copyWith(
        phase: activate ? ClimatePhase.start : ClimatePhase.stop,
        nextAt: clock().add(ClimateLimits.roundDelay),
        failures: failures,
      ),
    );
  }
}
