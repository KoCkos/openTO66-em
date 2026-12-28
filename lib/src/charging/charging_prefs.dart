/// Şarj tercihleri: tahmin hedefi (%) ve elektrik fiyatları (₺/kWh),
/// aracın AC şarj gücü.
///
/// GÜVENLİK: `targetPercent` YALNIZCA tahmin hedefidir; araca HİÇBİR komut
/// göndermez ve araçtaki şarj limitini değiştirmez. Hassas veri saklanmaz.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'charge_estimator.dart';
import 'charge_session_store.dart';

/// Tek dokunuşla seçilen hedefler; arada her tam yüzde de girilebilir.
const List<int> kChargeTargets = [80, 90, 100];

/// Seçilebilen hedef aralığı.
const int kMinChargeTarget = 50;
const int kMaxChargeTarget = 100;

bool isValidChargeTarget(int percent) =>
    percent >= kMinChargeTarget && percent <= kMaxChargeTarget;

/// Saklı değer → hedef; yoksa ya da geçersizse %100.
int sanitizeChargeTarget(int? stored) =>
    stored != null && isValidChargeTarget(stored) ? stored : kMaxChargeTarget;

class ChargingPrefs {
  const ChargingPrefs({
    this.targetPercent = 100,
    this.pricePerKwh,
    this.dcPricePerKwh,
    this.acKw = 11,
  });

  /// Tahmin hedefi: 50–100 arası tam yüzde (varsayılan 100).
  final int targetPercent;

  /// Opsiyonel elektrik fiyatı (₺/kWh): ev ve AC. DC fiyatı yoksa hepsi için.
  final double? pricePerKwh;

  /// Opsiyonel hızlı şarj (DC) fiyatı (₺/kWh).
  final double? dcPricePerKwh;

  /// Aracın en yüksek AC şarj gücü (11 ya da 22 kW); üstü DC sayılır.
  final int acKw;

  ChargingPrefs _with({int? targetPercent, int? acKw}) => ChargingPrefs(
    targetPercent: targetPercent ?? this.targetPercent,
    pricePerKwh: pricePerKwh,
    dcPricePerKwh: dcPricePerKwh,
    acKw: acKw ?? this.acKw,
  );
}

class ChargingPrefsNotifier extends StateNotifier<ChargingPrefs> {
  ChargingPrefsNotifier(this._prefs) : super(_read(_prefs));

  final SharedPreferences? _prefs;

  static ChargingPrefs _read(SharedPreferences? p) {
    final target = p?.getInt(ChargePrefKeys.targetPercent);
    return ChargingPrefs(
      targetPercent: sanitizeChargeTarget(target),
      pricePerKwh: _validPrice(p?.getDouble(ChargePrefKeys.pricePerKwh)),
      dcPricePerKwh: _validPrice(p?.getDouble(ChargePrefKeys.dcPricePerKwh)),
      acKw: ChargeEstimator.sanitizeAcKw(p?.getInt(ChargePrefKeys.acKw)),
    );
  }

  /// Tahmin hedefini değiştirir (yalnızca bu uygulamadaki tahmin).
  Future<void> setTarget(int percent) async {
    if (!isValidChargeTarget(percent)) return;
    state = state._with(targetPercent: percent);
    await _prefs?.setInt(ChargePrefKeys.targetPercent, percent);
  }

  /// AC şarj gücünü seçer; listede olmayan değer yok sayılır.
  Future<void> setAcKw(int kw) async {
    if (!ChargeEstimator.acChoicesKw.contains(kw)) return;
    state = state._with(acKw: kw);
    await _prefs?.setInt(ChargePrefKeys.acKw, kw);
  }

  /// Elektrik fiyatlarını ayarlar; null / geçersiz → temizler.
  Future<void> setPrices(double? price, double? dcPrice) async {
    state = ChargingPrefs(
      targetPercent: state.targetPercent,
      pricePerKwh: _validPrice(price),
      dcPricePerKwh: _validPrice(dcPrice),
      acKw: state.acKw,
    );
    await _store(ChargePrefKeys.pricePerKwh, state.pricePerKwh);
    await _store(ChargePrefKeys.dcPricePerKwh, state.dcPricePerKwh);
  }

  Future<void> _store(String key, double? value) async {
    if (value == null) {
      await _prefs?.remove(key);
    } else {
      await _prefs?.setDouble(key, value);
    }
  }
}

double? _validPrice(double? v) =>
    v != null && v.isFinite && v > 0 && v <= 1000 ? v : null;

/// Virgüllü/noktalı kullanıcı girdisini sayıya çevirir; geçersizse null.
double? parsePrice(String input) {
  final text = input.trim().replaceAll(',', '.');
  if (text.isEmpty) return null;
  return _validPrice(double.tryParse(text));
}
