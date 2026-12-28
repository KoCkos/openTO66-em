/// Klima süresi, sürdürme oturumu ve zamanlama planı (saf Dart).
///
/// GÜVENLİK: VIN, plaka ya da token burada tutulmaz; araç yalnızca geri
/// döndürülemez anahtarıyla ([ClimateSession.vehicleKey]) anılır.
library;

/// Uzaktan açılan klima 15 dakika sonra kendiliğinden kapanır. Daha uzun
/// süreler, kapandığı görülünce yeniden açılarak sağlanır.
enum ClimateDuration {
  m15(15, '15 dk'),
  m30(30, '30 dk'),
  h1(60, '1 saat'),
  h2(120, '2 saat'),
  untilOff(360, 'Ben kapatana kadar');

  const ClimateDuration(this.minutes, this.label);

  /// [untilOff] için bu değer güvenlik sınırıdır (6 saat).
  final int minutes;
  final String label;

  /// Uygulamanın sürdürmesi gerekiyor mu.
  bool get extended => this != ClimateDuration.m15;

  static ClimateDuration parse(Object? name) => values.firstWhere(
    (d) => d.name == name,
    orElse: () => ClimateDuration.m15,
  );
}

/// Oturumun sıradaki işi.
enum ClimatePhase {
  /// Açma komutu gönderilecek (plan başlangıcı ya da yeniden deneme).
  start,

  /// Komut gitti; durum izleniyor.
  watch,

  /// Süre doldu; kapatma sürüyor.
  stop,
}

DateTime? _date(Object? ms) =>
    ms is int ? DateTime.fromMillisecondsSinceEpoch(ms) : null;

class ClimateSession {
  const ClimateSession({
    required this.id,
    required this.vehicleKey,
    required this.target,
    required this.duration,
    required this.startedAt,
    required this.lastSentAt,
    required this.nextAt,
    this.phase = ClimatePhase.watch,
    this.onSeen = false,
    this.announce = false,
    this.failures = 0,
    this.planAt,
    this.stopMayComeAt,
  });

  final String id;
  final String vehicleKey;
  final double target;
  final ClimateDuration duration;
  final DateTime startedAt;

  /// Son açma komutunun (kabul ya da deneme) zamanı.
  final DateTime lastSentAt;

  /// Bir sonraki bakış zamanı.
  final DateTime nextAt;
  final ClimatePhase phase;

  /// Son komuttan beri klimanın açık olduğu görüldü.
  final bool onSeen;

  /// Planın açılışı daha doğrulanmadı; sonucu bildirilecek.
  final bool announce;

  /// Arka arkaya sonuçsuz kalan tur sayısı.
  final int failures;

  /// Plan komutu daha gönderilmedi: planlanan zaman.
  final DateTime? planAt;

  /// Daha önceki bir komutun 15 dakikası bu sıralarda dolabilir.
  final DateTime? stopMayComeAt;

  DateTime get deadline => startedAt.add(Duration(minutes: duration.minutes));

  ClimateSession copyWith({
    double? target,
    DateTime? lastSentAt,
    DateTime? nextAt,
    ClimatePhase? phase,
    bool? onSeen,
    int? failures,
    bool? announce,
    bool clearPlanAt = false,
    DateTime? stopMayComeAt,
  }) => ClimateSession(
    id: id,
    vehicleKey: vehicleKey,
    target: target ?? this.target,
    duration: duration,
    startedAt: startedAt,
    lastSentAt: lastSentAt ?? this.lastSentAt,
    nextAt: nextAt ?? this.nextAt,
    phase: phase ?? this.phase,
    onSeen: onSeen ?? this.onSeen,
    announce: announce ?? this.announce,
    failures: failures ?? this.failures,
    planAt: clearPlanAt ? null : planAt,
    stopMayComeAt: stopMayComeAt ?? this.stopMayComeAt,
  );

  /// Süre [now] anından yeniden sayılır; araçla ilgili bilinenler korunur.
  ClimateSession extendedFrom(DateTime now, ClimateDuration duration) {
    final stopping = phase == ClimatePhase.stop;
    return ClimateSession(
      id: id,
      vehicleKey: vehicleKey,
      target: target,
      duration: duration,
      startedAt: now,
      lastSentAt: lastSentAt,
      nextAt: stopping ? now : nextAt,
      phase: stopping ? ClimatePhase.watch : phase,
      onSeen: onSeen,
      announce: announce,
      failures: stopping ? 0 : failures,
      planAt: planAt,
      stopMayComeAt: stopMayComeAt,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'vehicle': vehicleKey,
    'target': target,
    'duration': duration.name,
    'startedAt': startedAt.millisecondsSinceEpoch,
    'lastSentAt': lastSentAt.millisecondsSinceEpoch,
    'nextAt': nextAt.millisecondsSinceEpoch,
    'phase': phase.name,
    'onSeen': onSeen,
    'announce': announce,
    'failures': failures,
    'planAt': planAt?.millisecondsSinceEpoch,
    'stopMayComeAt': stopMayComeAt?.millisecondsSinceEpoch,
  };

  /// Eksik ya da bozuk kayıtta `null`: komut gönderilmez.
  static ClimateSession? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final vehicle = json['vehicle'];
    final target = json['target'];
    final duration = json['duration'];
    final phase = ClimatePhase.values.where((p) => p.name == json['phase']);
    final startedAt = _date(json['startedAt']);
    final lastSentAt = _date(json['lastSentAt']);
    final nextAt = _date(json['nextAt']);
    if (id is! String ||
        vehicle is! String ||
        target is! num ||
        target < 16 ||
        target > 30 ||
        phase.isEmpty ||
        !ClimateDuration.values.any((d) => d.name == duration) ||
        startedAt == null ||
        lastSentAt == null ||
        nextAt == null) {
      return null;
    }
    final failures = json['failures'];
    return ClimateSession(
      id: id,
      vehicleKey: vehicle,
      target: target.toDouble(),
      duration: ClimateDuration.parse(duration),
      startedAt: startedAt,
      lastSentAt: lastSentAt,
      nextAt: nextAt,
      phase: phase.first,
      onSeen: json['onSeen'] == true,
      announce: json['announce'] == true,
      failures: failures is int ? failures : 0,
      planAt: _date(json['planAt']),
      stopMayComeAt: _date(json['stopMayComeAt']),
    );
  }
}

/// En çok bu kadar plan olur; her planın sabit bir alarm kimliği vardır.
const int kMaxClimatePlans = 20;

class ClimatePlan {
  const ClimatePlan({
    required this.slot,
    required this.vehicleKey,
    required this.hour,
    required this.minute,
    this.days = const {},
    this.target = 21,
    this.duration = ClimateDuration.m15,
    this.label = '',
    this.enabled = true,
    this.nextAt,
  });

  /// 0–19.
  final int slot;
  final String vehicleKey;
  final int hour;
  final int minute;

  /// 1 (Pazartesi) – 7 (Pazar); boşsa bir kez.
  final Set<int> days;
  final double target;
  final ClimateDuration duration;
  final String label;
  final bool enabled;
  final DateTime? nextAt;

  bool get once => days.isEmpty;

  /// [from]'dan sonraki ilk çalışma (yerel saat).
  DateTime nextAfter(DateTime from) {
    for (var i = 0; ; i++) {
      final at = DateTime(from.year, from.month, from.day + i, hour, minute);
      if (at.isAfter(from) && (once || days.contains(at.weekday))) return at;
    }
  }

  ClimatePlan copyWith({
    int? slot,
    bool? enabled,
    DateTime? nextAt,
    bool clearNextAt = false,
  }) => ClimatePlan(
    slot: slot ?? this.slot,
    vehicleKey: vehicleKey,
    hour: hour,
    minute: minute,
    days: days,
    target: target,
    duration: duration,
    label: label,
    enabled: enabled ?? this.enabled,
    nextAt: clearNextAt ? null : nextAt ?? this.nextAt,
  );

  Map<String, Object?> toJson() => {
    'slot': slot,
    'vehicle': vehicleKey,
    'hour': hour,
    'minute': minute,
    'days': days.toList()..sort(),
    'target': target,
    'duration': duration.name,
    'label': label,
    'enabled': enabled,
    'nextAt': nextAt?.millisecondsSinceEpoch,
  };

  static ClimatePlan? fromJson(Object? json) {
    if (json is! Map) return null;
    final slot = json['slot'];
    final vehicle = json['vehicle'];
    final hour = json['hour'];
    final minute = json['minute'];
    final target = json['target'];
    final days = json['days'];
    final label = json['label'];
    if (slot is! int ||
        slot < 0 ||
        slot >= kMaxClimatePlans ||
        vehicle is! String ||
        hour is! int ||
        hour < 0 ||
        hour > 23 ||
        minute is! int ||
        minute < 0 ||
        minute > 59 ||
        target is! num ||
        target < 16 ||
        target > 30 ||
        days is! List ||
        days.any((d) => d is! int || d < 1 || d > 7)) {
      return null;
    }
    return ClimatePlan(
      slot: slot,
      vehicleKey: vehicle,
      hour: hour,
      minute: minute,
      days: days.cast<int>().toSet(),
      target: target.toDouble(),
      duration: ClimateDuration.parse(json['duration']),
      label: label is String ? label : '',
      enabled: json['enabled'] == true,
      nextAt: _date(json['nextAt']),
    );
  }
}

/// Dosyada tutulan her şey.
class ClimateData {
  const ClimateData({
    this.vehicleKey,
    this.session,
    this.plans = const [],
    this.lastOnAt,
  });

  /// Seçili araç; çıkış yapılınca `null` olur ve hiçbir plan çalışmaz.
  final String? vehicleKey;
  final ClimateSession? session;
  final List<ClimatePlan> plans;

  /// Bu aracın son açma komutu; kapatılınca silinir. Aracın 15 dakikası
  /// buradan sayılıyor olabilir.
  final DateTime? lastOnAt;

  ClimatePlan? plan(int slot) => plans.where((p) => p.slot == slot).firstOrNull;

  /// Seçili araçta çalışacak planlar.
  Iterable<ClimatePlan> get armed => plans.where(
    (p) => p.enabled && p.nextAt != null && p.vehicleKey == vehicleKey,
  );

  ClimateData withSession(ClimateSession? s) => ClimateData(
    vehicleKey: vehicleKey,
    session: s,
    plans: plans,
    lastOnAt: lastOnAt,
  );

  ClimateData withPlans(List<ClimatePlan> p) => ClimateData(
    vehicleKey: vehicleKey,
    session: session,
    plans: p,
    lastOnAt: lastOnAt,
  );

  ClimateData withVehicle(String? key) => ClimateData(
    vehicleKey: key,
    session: session,
    plans: plans,
    lastOnAt: key == vehicleKey ? lastOnAt : null,
  );

  ClimateData withLastOn(DateTime? at) => ClimateData(
    vehicleKey: vehicleKey,
    session: session,
    plans: plans,
    lastOnAt: at,
  );

  Map<String, Object?> toJson() => {
    'version': 1,
    'vehicle': vehicleKey,
    'lastOnAt': lastOnAt?.millisecondsSinceEpoch,
    'session': session?.toJson(),
    'plans': [for (final p in plans) p.toJson()],
  };

  static ClimateData fromJson(Object? json) {
    if (json is! Map || json['version'] != 1) {
      throw const FormatException('klima kaydı');
    }
    final vehicle = json['vehicle'];
    final plans = json['plans'];
    return ClimateData(
      vehicleKey: vehicle is String ? vehicle : null,
      lastOnAt: _date(json['lastOnAt']),
      session: ClimateSession.fromJson(json['session']),
      plans: [
        if (plans is List)
          for (final p in plans) ?ClimatePlan.fromJson(p),
      ],
    );
  }
}

String clockText(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:'
    '${t.minute.toString().padLeft(2, '0')}';

/// "14:45'e", "14:30'a" gibi: ek, saatin okunuşuna göre seçilir.
String clockTo(DateTime t) {
  const units = ['', 'e', 'ye', 'e', 'e', 'e', 'ya', 'ye', 'e', 'a'];
  const tens = ['a', 'a', 'ye', 'a', 'a', 'ye'];
  final n = t.minute != 0 ? t.minute : t.hour;
  final suffix = n == 0
      ? 'a'
      : n % 10 != 0
      ? units[n % 10]
      : tens[n ~/ 10];
  return "${clockText(t)}'$suffix";
}

const List<String> kDayNames = [
  'Pzt',
  'Sal',
  'Çar',
  'Per',
  'Cum',
  'Cmt',
  'Paz',
];

/// "Bugün 07:30", "Yarın 07:30", "Cum 07:30".
String nextRunText(DateTime at, DateTime now) {
  final days = DateTime.utc(
    at.year,
    at.month,
    at.day,
  ).difference(DateTime.utc(now.year, now.month, now.day)).inDays;
  final day = switch (days) {
    0 => 'Bugün',
    1 => 'Yarın',
    > 1 && < 7 => kDayNames[at.weekday - 1],
    _ => '${at.day}.${at.month}',
  };
  return '$day ${clockText(at)}';
}

/// "14:45'e kadar" ya da süresiz oturumda güvenlik sınırıyla.
String sessionUntilText(ClimateSession s) =>
    s.duration == ClimateDuration.untilOff
    ? 'siz kapatana kadar, en geç ${clockText(s.deadline)}'
    : '${clockTo(s.deadline)} kadar';
