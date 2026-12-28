/// Ekranın ve düğmelerin oturum/plan işlemleri. Buradan komut gönderilmez.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'climate_engine.dart';
import 'climate_model.dart';
import 'climate_runner.dart';
import 'climate_store.dart';

class ClimateSessions extends ChangeNotifier {
  ClimateSessions({
    required this.store,
    required this.platform,
    required this.readDuration,
    required this.writeDuration,
    this.clock = DateTime.now,
    this.log = _silent,
    this.tick,
  });

  final ClimateStore store;
  final ClimatePlatform platform;
  final ClimateDuration Function() readDuration;
  final Future<void> Function(ClimateDuration d) writeDuration;
  final DateTime Function() clock;
  final void Function(String line) log;

  /// Yalnızca iOS: uygulama açıkken oturumu yürütür.
  final Future<void> Function()? tick;

  /// Uygulama öne geldi / arkaya gitti (yalnızca iOS kullanır).
  void Function(bool active)? lifecycle;

  void paused() => lifecycle?.call(false);

  static void _silent(String line) {}

  ClimateData data = const ClimateData();

  bool _permitted = true;
  bool _syncFailed = false;

  /// Alarm izni var ve son alarm kurulabildi.
  bool get allowed => _permitted && !_syncFailed;

  /// Arka planda komut gönderilemeyen sistem.
  bool get foregroundOnly => tick != null;

  Future<void> _queue = Future<void>.value();
  bool _disposed = false;

  ClimateDuration get duration => readDuration();

  Future<void> setDuration(ClimateDuration d) async {
    await writeDuration(d);
    _changed();
  }

  /// Süre seçildi. Klima açıksa ya da oturum sürüyorsa seçim hemen, şu andan
  /// başlayarak uygulanır; 15 dakika seçilirse sürdürme biter.
  Future<void> chooseDuration(
    ClimateDuration d, {
    String? vehicleKey,
    double target = 21,
    bool climateOn = false,
  }) async {
    await setDuration(d);
    if (vehicleKey == null) return;
    if (d.extended) {
      _permitted = await platform.canSchedule();
      _changed();
      if (!_permitted) return;
    }
    await _change((data) {
      final now = clock();
      final s = data.session;
      if (s != null && s.vehicleKey == vehicleKey) {
        if (!d.extended) {
          log('oturum bitti: 15 dakika seçildi');
          return data.withSession(null);
        }
        log('oturumun süresi değişti: ${d.name}');
        return data.withSession(s.extendedFrom(now, d));
      }
      if (!d.extended || !climateOn) return data;
      final last = data.vehicleKey == vehicleKey ? data.lastOnAt : null;
      final known =
          last != null &&
          !last.isAfter(now) &&
          now.difference(last) < ClimateLimits.carStops;
      final fresh = newSession(
        now: now,
        vehicleKey: vehicleKey,
        target: target,
        duration: d,
        lastOnAt: known ? last : null,
      );
      log('açık klimaya oturum kuruldu: ${d.name}');
      return data
          .withVehicle(vehicleKey)
          .withSession(
            known
                ? accepted(fresh, last).copyWith(onSeen: true)
                // Başka yerden açılmış: ne zaman kapanacağı bilinmiyor, erken
                // kapanma "biri kapattı" sayılmaz.
                : fresh.copyWith(stopMayComeAt: now),
          );
    });
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  /// İşlemler sırayla yapılır; hata kullanıcının isteğini engellemez.
  Future<void> _run(Future<void> Function() job) {
    return _queue = _queue.then((_) async {
      try {
        await job();
      } on Object catch (e) {
        log('kayıt güncellenemedi: ${e.runtimeType}');
      }
    });
  }

  Future<void> _change(
    ClimateData Function(ClimateData d) change, {
    bool sync = false,
  }) => _run(() async {
    var changed = false;
    data = await store.update((old) {
      final next = change(old);
      changed = !identical(old, next);
      return next;
    });
    if (changed || sync) {
      try {
        await platform.sync(data);
        _syncFailed = false;
      } on Object catch (e) {
        _syncFailed = true;
        log('alarm kurulamadı: ${e.runtimeType}');
      }
    }
    _changed();
  });

  /// Kaydı ve alarm iznini yeniden okur.
  Future<void> refresh() => _run(() async {
    data = await store.read();
    _permitted = await platform.canSchedule();
    _changed();
  });

  /// Açılışta: saat dilimi değiştiyse planlar yeniden hesaplanır, alarmlar
  /// yeniden kurulur. Zamanı geçmiş plana dokunulmaz (alarm turu atlar).
  Future<void> resync() async {
    final now = clock();
    await _change(
      (d) => d.withPlans([
        for (final p in d.plans)
          p.enabled && p.nextAt != null && p.nextAt!.isAfter(now)
              ? p.copyWith(nextAt: p.nextAfter(now))
              : p,
      ]),
      sync: true,
    );
    lifecycle?.call(true);
    await refresh();
    final s = data.session;
    log(
      'açılış: alarm izni ${allowed ? 'var' : 'yok'}, '
      'oturum ${s == null ? 'yok' : 'var'}, ${data.armed.length} etkin plan',
    );
    await tick?.call();
  }

  Future<void> resumed() async {
    lifecycle?.call(true);
    await refresh();
    if (tick == null) {
      await _change((d) => d, sync: true);
    } else {
      await tick!();
      await refresh();
    }
  }

  /// Kullanıcı klimayı açtı. 15 dakikadan uzun süre seçiliyse oturum kurulur ve
  /// kimliği döner; değilse varsa eski oturum biter.
  Future<({String? id, String? notice})> begin(
    String vehicleKey,
    double target,
  ) async {
    final duration = readDuration();
    // Uzatılmasa da komutun zamanı tutulur.
    Future<void> only(String why) => _change((d) {
      if (d.session != null) log('oturum bitti: $why');
      return d.withVehicle(vehicleKey).withSession(null).withLastOn(clock());
    });
    if (!duration.extended) {
      await only('yeni istek 15 dakikalık');
      return (id: null, notice: null);
    }
    if (!await platform.canSchedule()) {
      _permitted = false;
      await only('alarm izni yok');
      return (
        id: null,
        notice:
            'Alarm izni olmadığı için süre uzatılamıyor; klima 15 dakika '
            'çalışır.',
      );
    }
    _permitted = true;
    String? id;
    await _change((d) {
      final s = newSession(
        now: clock(),
        vehicleKey: vehicleKey,
        target: target,
        duration: duration,
        lastOnAt: d.vehicleKey == vehicleKey ? d.lastOnAt : null,
      );
      id = s.id;
      log('oturum kuruldu: ${duration.name}');
      return d.withVehicle(vehicleKey).withSession(s).withLastOn(clock());
    });
    return (
      id: id,
      notice: id == null
          ? 'Süre kaydedilemedi; klima 15 dakika çalışır.'
          : allowed
          ? null
          : 'Alarm kurulamadı; klima 15 dakika çalışır.',
    );
  }

  Future<void> _edit(
    String id,
    ClimateSession Function(ClimateSession s) change,
  ) => _change(
    (d) => d.session?.id == id ? d.withSession(change(d.session!)) : d,
  );

  /// Araç komutu kabul etti.
  Future<void> accept(String id, {bool seen = false}) =>
      _edit(id, (s) => accepted(s, clock()).copyWith(onSeen: seen));

  /// Yanıt gelmedi; komut gecikmeli uygulanabilir.
  Future<void> unresolved(String id) => _edit(id, (s) => accepted(s, clock()));

  Future<void> remove(String id, String why) => _change((d) {
    if (d.session?.id != id) return d;
    log('oturum kaldırıldı: $why');
    return d.withSession(null);
  });

  /// Kullanıcı klimayı kapatıyor: oturum komuttan önce biter.
  Future<void> turnOff() => _change((d) {
    if (d.session == null && d.lastOnAt == null) return d;
    if (d.session != null) log('oturum bitti: kullanıcı kapattı');
    return d.withSession(null).withLastOn(null);
  });

  /// Kullanıcı bitirdi: kayıt hemen silinir, komut gönderilmez.
  Future<void> cancel(String why) => _change((d) {
    if (d.session == null) return d;
    log('oturum bitti: $why');
    return d.withSession(null);
  });

  Future<void> setTarget(double target) => _change((d) {
    final s = d.session;
    if (s == null || s.target == target) return d;
    return d.withSession(s.copyWith(target: target));
  });

  /// Uygulamada okunan klima durumu.
  Future<void> observed(String vehicleKey, bool on) => _change((d) {
    final s = d.session;
    if (s == null || s.vehicleKey != vehicleKey) return d;
    final next = observe(s, on ? CarClimate.on : CarClimate.off, clock());
    if (next == null) {
      log('oturum bitti: ${ClimateEnd.turnedOff.text}');
      return d.withSession(null);
    }
    return next.onSeen == s.onSeen ? d : d.withSession(next);
  });

  /// Araç seçildi: başka aracın oturumu biter, planları çalışmaz.
  Future<void> vehicleSelected(String key) async {
    final now = clock();
    await _change((d) {
      if (d.vehicleKey == key && (d.session?.vehicleKey ?? key) == key) {
        return d;
      }
      var next = d.withVehicle(key);
      if (d.session != null && d.session!.vehicleKey != key) {
        log('oturum bitti: araç değişti');
        next = next.withSession(null);
      }
      // Araç seçili değilken geçen zamanlar çalıştırılmaz.
      return next.withPlans([
        for (final p in next.plans)
          p.vehicleKey == key && p.nextAt != null && !p.nextAt!.isAfter(now)
              ? p.once
                    ? p.copyWith(enabled: false, clearNextAt: true)
                    : p.copyWith(nextAt: p.nextAfter(now))
              : p,
      ]);
    });
  }

  /// Çıkış ya da API dosyasının kaldırılması.
  Future<void> signedOut() => _change((d) {
    if (d.vehicleKey == null && d.session == null) return d;
    log('oturum ve planlar durdu: çıkış');
    return d.withSession(null).withVehicle(null);
  });

  /// Ekler ya da değiştirir (`slot < 0` → yeni). Yer yoksa `false`.
  Future<bool> savePlan(ClimatePlan plan) async {
    var saved = false;
    final now = clock();
    await _change((d) {
      var slot = plan.slot;
      if (slot < 0) {
        final used = {for (final p in d.plans) p.slot};
        slot = 0;
        while (used.contains(slot)) {
          slot++;
        }
        if (slot >= kMaxClimatePlans) return d;
      }
      final ready = plan.copyWith(slot: slot, clearNextAt: true);
      final next = ready.enabled
          ? ready.copyWith(nextAt: ready.nextAfter(now))
          : ready;
      saved = true;
      log('plan $slot kaydedildi (${next.enabled ? 'açık' : 'kapalı'})');
      return d.withPlans([
        for (final p in d.plans)
          if (p.slot != slot) p,
        next,
      ]);
    });
    return saved;
  }

  Future<void> deletePlan(int slot) => _change((d) {
    log('plan $slot silindi');
    return d.withPlans([
      for (final p in d.plans)
        if (p.slot != slot) p,
    ]);
  });

  Future<void> setEnabled(int slot, bool on) async {
    final plan = data.plan(slot);
    if (plan != null) await savePlan(plan.copyWith(enabled: on));
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
