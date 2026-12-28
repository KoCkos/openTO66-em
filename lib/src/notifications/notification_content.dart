/// Olay → bildirim metni/kanal/payload eşlemesi (saf Dart).
///
/// GÜVENLİK: Metin ve payload'a VIN, plaka, konum, token ASLA girmez; yalnızca
/// yüzde, kWh, km ve sabit rota anahtarları kullanılır (tarama testi vardır).
library;

import '../background/monitor_engine.dart';
import '../ble/car_status.dart';

/// Android kanalları (spec §5).
enum NotifyChannel {
  charge('charge', 'Şarj', 'Şarj başladı, tamamlandı ve durdu bildirimleri.'),
  alerts(
    'alerts',
    'Uyarılar',
    'Şarj hatası, düşük batarya ve oturum uyarıları.',
  ),
  live(
    'live_charge',
    'Canlı şarj',
    'Şarj sırasında sessiz, kalıcı ilerleme bildirimi.',
  ),
  climate(
    'climate',
    'Klima',
    'Klima sürdürme ve zamanlanmış klima bildirimleri.',
  );

  const NotifyChannel(this.id, this.title, this.description);

  final String id;
  final String title;
  final String description;
}

/// Bildirime dokununca açılacak ekran. Payload YALNIZCA bu sabit anahtarlardır.
enum NotifyTarget {
  charging('opento66:charging'),
  vehicle('opento66:vehicle'),

  // Yalnızca ana ekran widget'larının düğmeleri kullanır.
  climate('opento66:climate'),
  key('opento66:key'),
  route('opento66:route');

  const NotifyTarget(this.payload);

  final String payload;

  /// Güvenli ayrıştırma: bilinmeyen/bozuk payload → null (yok sayılır).
  static NotifyTarget? parse(String? payload) {
    for (final t in values) {
      if (t.payload == payload) return t;
    }
    return null;
  }
}

class NotificationContent {
  const NotificationContent({
    required this.id,
    required this.title,
    required this.body,
    required this.channel,
    required this.target,
    this.silent = false,
    this.ongoing = false,
  });

  final int id;
  final String title;
  final String body;
  final NotifyChannel channel;
  final NotifyTarget target;

  /// Sessiz saatlerde sessiz teslim.
  final bool silent;

  /// Kaydırıp kapatılamayan durum bildirimi (Android).
  final bool ongoing;

  String get payload => target.payload;

  NotificationContent withSilent(bool v) => NotificationContent(
    id: id,
    title: title,
    body: body,
    channel: channel,
    target: target,
    silent: v,
    ongoing: ongoing,
  );
}

/// "Uzaklaşınca kilitle" sonucunun kimliği; yenisi eskisinin yerine geçer.
const int kWalkAwayNotificationId = 1100;

/// Canlı şarj bildiriminin kimliği (ön plan servisi ile aynı).
const int kLiveNotificationId = 256;

/// Türkçe ondalık: 38.2 → "38,2".
String _num(double v, {int digits = 1}) =>
    v.toStringAsFixed(digits).replaceAll('.', ',');

String _pct(int? v) => v == null ? '' : '%$v';

NotificationContent contentFor(VehicleEvent e, {bool silent = false}) {
  final soc = _pct(e.soc);
  String join(List<String> parts) =>
      parts.where((p) => p.isNotEmpty).join(' · ');
  const alerts = NotifyChannel.alerts;
  const charge = NotifyChannel.charge;
  final id = 1000 + e.type.index;

  NotificationContent make(
    String title,
    String body,
    NotifyChannel ch,
    NotifyTarget target,
  ) => NotificationContent(
    id: id,
    title: title,
    body: body,
    channel: ch,
    target: target,
    silent: silent,
  );

  switch (e.type) {
    case VehicleEventType.chargeStarted:
      return make(
        join(['Şarj başladı', soc]),
        'Aracınız şarj oluyor.',
        charge,
        NotifyTarget.charging,
      );
    case VehicleEventType.pluggedNotCharging:
      return make(
        'Fiş takılı ama şarj başlamadı',
        'Kabloyu ve şarj istasyonunu kontrol edin.',
        charge,
        NotifyTarget.charging,
      );
    case VehicleEventType.chargeTargetReached:
      return make(
        join(['Hedefe ulaşıldı', soc]),
        'Şarj hedefinize ulaşıldı.',
        charge,
        NotifyTarget.charging,
      );
    case VehicleEventType.chargeCompleted:
      final kwh = e.addedKwh;
      return make(
        join(['Şarj tamamlandı', soc, if (kwh != null) '+${_num(kwh)} kWh']),
        'Şarj bitti.',
        charge,
        NotifyTarget.charging,
      );
    case VehicleEventType.chargeStoppedEarly:
      return make(
        e.soc == null ? 'Şarj durdu' : "Şarj durdu · %${e.soc}'te",
        'Şarj hedefe ulaşmadan sona erdi.',
        charge,
        NotifyTarget.charging,
      );
    case VehicleEventType.chargeError:
      return make(
        join(['Şarj hatası', soc]),
        'Şarj bir hata nedeniyle durdu. Kabloyu ve istasyonu kontrol edin.',
        alerts,
        NotifyTarget.charging,
      );
    case VehicleEventType.chargeInterruptions:
      return make(
        'Bu şarjda ${e.count ?? 3} kesinti oldu',
        'Şarj sırasında araç kısa süreli beklemeye geçti.',
        charge,
        NotifyTarget.charging,
      );
    case VehicleEventType.lowBattery12v:
      return make(
        e.percent12v == null
            ? '12V akü düşük'
            : '12V akü düşük · %${e.percent12v}',
        'Aracı uzun süre kullanmayacaksanız akü durumunu kontrol edin.',
        alerts,
        NotifyTarget.vehicle,
      );
    case VehicleEventType.lowHvBattery:
      final km = e.rangeKm;
      return make(
        join(['Batarya düşük', soc, if (km != null) '${km.round()} km']),
        'Şarj etmeyi unutmayın.',
        alerts,
        NotifyTarget.vehicle,
      );
    case VehicleEventType.otaAvailable:
      return make(
        'Yazılım güncellemesi var',
        'Araç için yeni bir yazılım güncellemesi bekliyor.',
        charge,
        NotifyTarget.vehicle,
      );
    case VehicleEventType.sessionExpired:
      return make(
        'Oturum yenilenmeli',
        "Bildirimlerin sürmesi için openTO66'yı açıp yeniden giriş yapın.",
        alerts,
        NotifyTarget.vehicle,
      );
    case VehicleEventType.leftOpen:
      return make(
        'Açık bırakılan olabilir',
        'Cam, kapı ve bagajı kontrol edin.',
        alerts,
        NotifyTarget.vehicle,
      );
  }
}

/// Açık cam/kapı uyarısı. Cam ve kapı eşlemesinin tamamı araçta gözlenmiş
/// değil (bkz. ble/car_status.dart), bu yüzden metin "olabilir" der.
NotificationContent openingsContent(CarOpenings o, {bool silent = false}) {
  final what = o.windows.isNotEmpty
      ? 'Cam'
      : o.doors.every((d) => d == 'Bagaj')
      ? 'Bagaj'
      : 'Kapı';
  final h = o.at.hour.toString().padLeft(2, '0');
  final m = o.at.minute.toString().padLeft(2, '0');
  final items = [
    for (final w in o.windows) '${w.label} cam %${w.percent}',
    ...o.doors,
  ];
  return NotificationContent(
    id: 1000 + VehicleEventType.leftOpen.index,
    title: '$what açık kalmış olabilir',
    body: '${items.join(', ')} · son okuma $h:$m',
    channel: NotifyChannel.alerts,
    target: NotifyTarget.vehicle,
    silent: silent,
  );
}

/// Canlı şarj bildirimi metni: "Şarj oluyor · %54 · 8,3 kW · ~15:05'te %100".
String liveChargeText({
  required int? soc,
  double? powerKw,
  DateTime? finishAt,
  int targetPercent = 100,
}) {
  final parts = <String>['Şarj oluyor'];
  if (soc != null) parts.add('%$soc');
  if (powerKw != null) parts.add('${_num(powerKw)} kW');
  if (finishAt != null) {
    final hh = finishAt.hour.toString().padLeft(2, '0');
    final mm = finishAt.minute.toString().padLeft(2, '0');
    parts.add("~$hh:$mm'te %$targetPercent");
  }
  return parts.join(' · ');
}

/// Klima bildirimlerinin kimlikleri.
const int kClimateOngoingId = 2000;
const int _climateEventId = 2001;
const int _climatePlanId = 2100;

NotificationContent _climate(
  int id,
  String title,
  String body, {
  bool ongoing = false,
}) => NotificationContent(
  id: id,
  title: title,
  body: body,
  channel: NotifyChannel.climate,
  target: NotifyTarget.climate,
  silent: ongoing,
  ongoing: ongoing,
);

/// [detail]: "14:45'e kadar · 22°".
NotificationContent climateOngoing(String detail, {bool opening = false}) =>
    _climate(
      kClimateOngoingId,
      opening ? 'Klima açılıyor' : 'Klima açık tutuluyor',
      detail,
      ongoing: true,
    );

NotificationContent climatePlanStarted(double target) => _climate(
  _climateEventId,
  'Zamanlanmış klima açıldı',
  '${target.round()}° için açma komutu gönderildi.',
);

NotificationContent climatePlanSkipped(int? slot, String why) => _climate(
  slot == null ? _climateEventId : _climatePlanId + slot,
  'Zamanlanmış klima açılmadı',
  'Neden: $why.',
);

NotificationContent climateEnded(String why) =>
    _climate(_climateEventId, 'Klima sürdürme bitti', 'Neden: $why.');

NotificationContent climateResumeReminder() =>
    _climate(0, 'Klima', 'Klima kapanmış olabilir. Sürdürmek için dokunun.');

NotificationContent climatePlanReminder() =>
    _climate(0, 'Klima', 'Klima zamanı: açmak için dokunun.');
