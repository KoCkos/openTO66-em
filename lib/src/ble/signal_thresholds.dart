/// Sinyal yumuşatma ve "Otomatik kilit" eşikleri. Saf Dart.
///
/// Hazır değerler TAHMİNDİR; gerçek araçta ölçülmedi. Telefon, cep ve araç
/// farklı olduğu için kullanıcı kendi eşiğini "Mesafeyi ayarla" ile ölçer.
library;

import 'dart:math' as math;

/// Hassasiyet: kilidin ne kadar uzakta gönderileceği, kilidin ne kadar
/// yakında açılacağı.
enum WalkAwaySensitivity {
  near('Yakın', -76, -64),
  medium('Orta', -82, -70),
  far('Uzak', -88, -76);

  const WalkAwaySensitivity(this.label, this.farDbm, this.approachDbm);

  final String label;

  /// Ortanca sinyal bunun altına inince "uzak" sayılır.
  final int farDbm;

  /// Ortanca sinyal bu değer ve üstündeyse kilit açılacak kadar yakındır.
  final int approachDbm;
}

/// Sinyalin ortancası. 0, 127 ve pozitif değerler geçersizdir.
class SignalWindow {
  SignalWindow({required this.size, required this.minSamples});

  final int size;
  final int minSamples;
  final List<int> _values = <int>[];

  /// Örneği ekler; yeterli örnek yoksa ya da örnek geçersizse `null`.
  int? add(int rssi) {
    if (rssi >= 0) return null;
    _values.add(rssi);
    if (_values.length > size) _values.removeAt(0);
    return _values.length < minSamples ? null : median(_values);
  }

  void clear() => _values.clear();

  static int median(List<int> values) {
    final sorted = [...values]..sort();
    return sorted[sorted.length ~/ 2];
  }
}

/// Kullanımdaki eşikler (dBm).
class SignalThresholds {
  const SignalThresholds({
    required this.armNear,
    required this.approachNear,
    required this.far,
    this.calibrated = false,
  });

  factory SignalThresholds.of(
    WalkAwaySensitivity sensitivity, {
    int? near,
    int? far,
  }) {
    if (near != null && far != null) {
      return SignalThresholds(
        armNear: near,
        approachNear: near,
        far: far,
        calibrated: true,
      );
    }
    return SignalThresholds(
      armNear: defaultArmNear,
      approachNear: sensitivity.approachDbm,
      far: sensitivity.farDbm,
    );
  }

  /// Uzaklaşınca kilitlemenin kurulması için gereken yakınlık (ayarsız).
  static const int defaultArmNear = -72;

  /// Ölçümde yanında ve uzakta arasında gereken en az fark (dB).
  static const int minDifference = 14;

  /// İki eşik arasında bırakılan en az boşluk (dB).
  static const int minGap = 8;

  /// Ortanca bu değer ve üstündeyse telefon yakın sayılır (kilidin kurulması).
  final int armNear;

  /// Kilidin açılması için gereken yakınlık.
  final int approachNear;

  /// Ortanca bunun altındaysa uzak.
  final int far;

  /// Kullanıcının kendi ölçümünden mi?
  final bool calibrated;

  /// Ölçülen iki ortancadan eşikler; fark yetersizse `null`.
  static ({int near, int far})? fromMeasurement(int nearby, int away) {
    final diff = nearby - away;
    if (diff < minDifference) return null;
    var near = (nearby - diff / 3).round().clamp(-85, -45);
    var far = (away + diff / 4).round().clamp(-96, -55);
    far = math.min(far, near - minGap);
    near = math.max(near, far + minGap);
    return (near: near, far: far);
  }
}
