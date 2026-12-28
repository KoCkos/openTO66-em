/// "Yaklaşınca aç" kararı: kilidin ne zaman (ve en çok bir kez) açılacağı ve
/// kapı açılmazsa ne zaman yeniden kilitleneceği.
///
/// Kilit açmak geri dönüşü olmayan bir risktir; bu yüzden karar yalnızca
/// aşağıdakilerin HEPSİ birlikteyken verilir:
///  1. Doğrulanmış ve taze araç durumu "kilitli" diyor.
///  2. Araç son kilitlenme/kullanımdan beri uzaklaşıldığının kanıtı var.
///  3. Sinyal yeniden yakın ve yükselmiş.
///  4. Komut yürümüyor, son otomatik açmadan bu yana yeterince zaman geçmiş.
/// Telefon kilidi kuralı bu sınıfın dışında, komuttan önce denetlenir.
///
/// Saf Dart: ekran, eklenti ve araç erişimi yoktur.
library;

import 'dart:math' as math;

import 'car_status.dart';
import 'signal_thresholds.dart';

abstract final class ApproachLimits {
  static const int window = 3;
  static const int minSamples = 2;
  static const int nearSamples = 2;
  static const int farSamples = 3;

  /// Uzaktaki en düşük değere göre gereken yükseliş (dB).
  static const int rise = 10;

  /// Kopmada "zayıflıyordu" saymak için en güçlü değere göre düşüş (dB).
  static const int weakeningDrop = 8;

  /// Kopan bağlantının uzaklaşma sayılması için kesik kalması gereken süre.
  static const Duration lostAway = Duration(seconds: 60);

  /// Araç bu kadar beklenip görülmediyse uzaktaydık. Uyuyan araç da
  /// görünmeyebileceği için bu kanıtta sinyalin yükselmesi ayrıca aranır.
  static const Duration waitedAway = Duration(minutes: 2);

  /// Kilitlendikten sonra bu süre açılmaz: uzaklaşırken sinyalin bir anlık
  /// sıçraması yaklaşma sayılmasın.
  static const Duration settle = Duration(seconds: 20);

  /// Araç durumunun taze sayıldığı süre.
  static const Duration fresh = Duration(seconds: 5);

  /// İki otomatik açma arasındaki en kısa süre.
  static const Duration cooldown = Duration(minutes: 2);

  /// Komuttan sonra sonucun görülmesi için beklenen süre.
  static const Duration confirm = Duration(seconds: 5);

  /// Açılan araçta kapı açılmazsa yeniden kilitleme süresi.
  static const Duration relock = Duration(seconds: 60);

  /// Üst üste bu kadar otomatik açmada kapı hiç açılmadıysa kullanıcı araca
  /// gelmiyordur (araç eve yakın, sinyal dalgalanıyor): açma duraklar.
  static const int unopenedLimit = 2;
}

/// Dedektörün istediği iş. [unlock] ve [relock] komut, ötekiler bildirimdir.
enum ApproachAction {
  unlock,
  unlocked,
  relock,
  relocked,
  notSent,
  unconfirmed,
  relockFailed,
  linkLost,
  doorOpened,
}

enum _Phase { watching, unlocking, guarding, relocking }

class ApproachDetector {
  ApproachDetector({required this.clock, this.lastUnlockAt});

  static const int _locked = 1;
  static const int _unlocked = 2;

  final DateTime Function() clock;

  SignalThresholds thresholds = SignalThresholds.of(WalkAwaySensitivity.medium);

  /// Kapı açılmazsa yeniden kilitlensin mi?
  bool relockEnabled = true;

  /// Son otomatik açma; motor yeniden başlayınca da sayılsın diye saklanır.
  DateTime? lastUnlockAt;

  int _unopened = 0;

  /// Üst üste boşa açıldı; [allowAgain] ya da kullanıcının komutuna kadar
  /// açılmaz.
  bool get paused => _unopened >= ApproachLimits.unopenedLimit;

  /// Kullanıcı uygulamayı açtı.
  void allowAgain() => _unopened = 0;

  final SignalWindow _window = SignalWindow(
    size: ApproachLimits.window,
    minSamples: ApproachLimits.minSamples,
  );

  bool _connected = false;
  int? _lock;
  bool _open = false;
  DateTime? _statusAt;
  _Phase _phase = _Phase.watching;
  DateTime? _until;

  DateTime? _awayAt;
  DateTime? _lockedAt;

  /// Uzaklaşma, bağlantı kopup uzun süre dönmemesinden anlaşıldı: yeni
  /// bağlantıda yükseliş aranmaz.
  bool _fresh = false;
  int? _median;
  int? _peak;
  int? _lowest;
  int _nearCount = 0;
  int _farCount = 0;
  DateTime? _lostAt;

  /// Uzaklaşma kanıtının zamanı; yoksa kilit açılmaz.
  DateTime? get awayAt => _awayAt;
  int? get median => _median;
  int? get lowest => _lowest;

  /// Komutumuzun sonucu bekleniyor.
  bool get confirming =>
      _phase == _Phase.unlocking || _phase == _Phase.relocking;

  /// Otomatik açmadan sonra kapının açılması bekleniyor.
  bool get guarding => _phase == _Phase.guarding;

  bool get busyWithCar => _phase != _Phase.watching;

  /// Sinyal örneği yalnız kilitli araçta gerekir.
  bool get wantsSamples =>
      _connected && _lock == _locked && _phase == _Phase.watching;

  /// Koşulların neden sağlanmadığı (günlük için).
  String get waitingFor {
    if (_lock != _locked) return 'araç kilitli görünmüyor';
    if (paused) return 'üst üste boşa açıldı, duraklatıldı';
    if (_awayAt == null) return 'uzaklaşma kanıtı yok';
    if (_nearCount < ApproachLimits.nearSamples) return 'telefon yakın değil';
    if (!_risen) return 'sinyal yeterince yükselmedi';
    if (!_statusFresh) return 'araç durumu eski';
    if (!_settled) return 'araç yeni kilitlendi';
    if (_cooling) return 'son açmadan bu yana süre dolmadı';
    return 'hazır';
  }

  bool get _risen {
    final median = _median;
    final lowest = _lowest;
    return _fresh ||
        (median != null &&
            lowest != null &&
            median - lowest >= ApproachLimits.rise);
  }

  bool get _statusFresh {
    final at = _statusAt;
    return at != null && clock().difference(at) <= ApproachLimits.fresh;
  }

  bool get _settled {
    final at = _lockedAt;
    return at == null || clock().difference(at) >= ApproachLimits.settle;
  }

  bool get _cooling {
    final at = lastUnlockAt;
    return at != null && clock().difference(at) < ApproachLimits.cooldown;
  }

  /// Ayar kapandı, araç değişti ya da izleme durduruldu.
  void reset() {
    _connected = false;
    _lock = null;
    _statusAt = null;
    _phase = _Phase.watching;
    _until = null;
    _lostAt = null;
    _forget();
    _clearSamples();
  }

  /// Kullanıcı kendi komutunu verdi: kanıt silinir, yeniden kilitleme biter.
  void onUserAction() {
    _unopened = 0;
    _phase = _Phase.watching;
    _until = null;
    _lostAt = null;
    _forget();
  }

  /// Bağlantıyı uygulama bıraktı: kopma sayılmaz, kanıt bellekte kalır.
  void onReleased() {
    _connected = false;
    _lock = null;
    _statusAt = null;
    _phase = _Phase.watching;
    _until = null;
    _lostAt = null;
  }

  void onConnected() {
    if (_connected) return;
    _checkLost();
    _lostAt = null;
    _connected = true;
    _lock = null;
    _statusAt = null;
    _clearSamples();
  }

  /// Yeni kurulan bağlantı için araç [waited] kadar beklenmişti.
  void onWaited(Duration waited) {
    if (waited < ApproachLimits.waitedAway || _awayAt != null) return;
    _awayAt = clock();
    _fresh = false;
  }

  /// Bağlantı kendiliğinden koptu. [afterOwnLock]: bu bağlantıda uzaklaşınca
  /// kilitleme yapılmıştı.
  ApproachAction? onLinkLost({bool afterOwnLock = false}) {
    if (!_connected) return null;
    final median = _median;
    final peak = _peak;
    final interrupted = _phase != _Phase.watching;
    _connected = false;
    _lock = null;
    _statusAt = null;
    _phase = _Phase.watching;
    _until = null;
    if (interrupted) {
      // Araç açık kalmış olabilir; bu kopmadan kanıt çıkarılmaz.
      _forget();
      _lostAt = null;
      return ApproachAction.linkLost;
    }
    final weakening =
        median != null &&
        peak != null &&
        median < thresholds.approachNear &&
        median <= peak - ApproachLimits.weakeningDrop;
    _lostAt = afterOwnLock || weakening || _awayAt != null ? clock() : null;
    return null;
  }

  /// Durumu işler; bildirilecek bir sonuç varsa döndürür.
  ApproachAction? onStatus(CarStatus status) {
    if (!_connected) return null;
    final before = _lock;
    _lock = status.vehLockState;
    _open = status.openDoors.isNotEmpty;
    if (_open) _unopened = 0;
    _statusAt = clock();
    if (_lock == _locked && before == _unlocked) _lockedAt = clock();
    // Açık ya da yeni kilitlenen araç kullanılmıştır: kanıt baştan toplanır.
    if (_lock == _unlocked || (_lock == _locked && before == _unlocked)) {
      _forget();
    }
    switch (_phase) {
      case _Phase.watching:
        return null;
      case _Phase.unlocking:
        if (_lock != _unlocked) return null;
        if (relockEnabled) {
          _phase = _Phase.guarding;
          _until = clock().add(ApproachLimits.relock);
        } else {
          _phase = _Phase.watching;
          _until = null;
        }
        return ApproachAction.unlocked;
      case _Phase.guarding:
        if (_lock == _unlocked && !_open) return null;
        final opened = _open;
        _phase = _Phase.watching;
        _until = null;
        return opened ? ApproachAction.doorOpened : null;
      case _Phase.relocking:
        if (_lock != _locked) return null;
        _phase = _Phase.watching;
        _until = null;
        return ApproachAction.relocked;
    }
  }

  /// [busy]: başka bir komut yürüyor. [ApproachAction.unlock] dönerse çağıran
  /// telefon kilidi kuralını denetler; göndermeye karar verirse
  /// [beginUnlock] çağırır.
  ApproachAction? onSample(int rssi, {bool busy = false}) {
    if (rssi >= 0 || !wantsSamples) return null;
    final median = _window.add(rssi);
    if (median == null) return null;
    _median = median;
    _peak = math.max(_peak ?? median, median);
    _lowest = math.min(_lowest ?? median, median);
    _farCount = median < thresholds.far ? _farCount + 1 : 0;
    if (_farCount >= ApproachLimits.farSamples) {
      _awayAt = clock();
      _fresh = false;
    }
    _nearCount = median >= thresholds.approachNear ? _nearCount + 1 : 0;
    final ready =
        _awayAt != null &&
        !paused &&
        _nearCount >= ApproachLimits.nearSamples &&
        _risen &&
        _statusFresh &&
        _settled &&
        !_cooling &&
        !busy;
    return ready ? ApproachAction.unlock : null;
  }

  /// Kilit açma gönderiliyor: kanıt tüketilir, bir daha denenmez.
  void beginUnlock() {
    _forget();
    _unopened++;
    lastUnlockAt = clock();
    _phase = _Phase.unlocking;
    _until = null;
  }

  /// Komut çağrısı döndü. [sent] yanlışsa araca hiçbir şey gitmemiştir.
  ApproachAction? onCommandDone({required bool sent}) {
    if (!confirming) return null;
    if (!sent) {
      final relock = _phase == _Phase.relocking;
      _phase = _Phase.watching;
      return relock ? ApproachAction.relockFailed : ApproachAction.notSent;
    }
    _until = clock().add(ApproachLimits.confirm);
    return null;
  }

  ApproachAction? tick() {
    _checkLost();
    final until = _until;
    if (until == null || clock().isBefore(until)) return null;
    _until = null;
    switch (_phase) {
      case _Phase.watching:
        return null;
      case _Phase.unlocking:
        _phase = _Phase.watching;
        return ApproachAction.unconfirmed;
      case _Phase.guarding:
        if (!_connected || _lock != _unlocked || !_statusFresh) {
          _phase = _Phase.watching;
          return ApproachAction.linkLost;
        }
        if (_open) {
          _phase = _Phase.watching;
          return ApproachAction.doorOpened;
        }
        _phase = _Phase.relocking;
        return ApproachAction.relock;
      case _Phase.relocking:
        _phase = _Phase.watching;
        return ApproachAction.relockFailed;
    }
  }

  void _checkLost() {
    final lost = _lostAt;
    if (lost == null || _connected) return;
    if (clock().difference(lost) < ApproachLimits.lostAway) return;
    _awayAt = clock();
    _fresh = true;
    _lostAt = null;
  }

  void _forget() {
    _awayAt = null;
    _fresh = false;
    _lowest = null;
    _farCount = 0;
  }

  void _clearSamples() {
    _window.clear();
    _median = null;
    _peak = null;
    _nearCount = 0;
    _farCount = 0;
    if (_awayAt == null) _lowest = null;
  }
}
