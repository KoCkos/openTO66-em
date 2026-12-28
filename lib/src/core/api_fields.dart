/// API dosyasının herkese açık alan adları (docs/API-DOSYASI.md) ve teşhis
/// günlüğü için dosya raporu.
///
/// GÜVENLİK: Buradan yalnızca alan ADI çıkar; değer, uzunluk veya özet çıkmaz.
library;

/// Sabit şema listesi. `ApiPath` ile eşitliği testle denetlenir.
const List<String> kApiFieldNames = [
  'format',
  'version',
  'name',
  'auth.authorizeEndpoint',
  'auth.tokenEndpoint',
  'auth.clientId',
  'auth.redirectUri',
  'auth.callbackScheme',
  'auth.scope',
  'hosts.vehicle',
  'hosts.navigation',
  'hosts.climate',
  'hosts.climatePort',
  'hosts.support',
  'headers',
  'paths.otaUpdate',
  'paths.vehicleList',
  'paths.vehicleInfo',
  'paths.configuration',
  'paths.navVehicles',
  'paths.route',
  'paths.driveBase',
  'paths.driveWeekly',
  'paths.driveMonthly',
  'paths.driveAnnual',
  'paths.driveJourneys',
  'paths.navJourneys',
  'paths.climateStatus',
  'paths.climateCommand',
  'paths.certificateList',
  'paths.certificateGet',
  'paths.certificateCreate',
  'paths.certificateDelete',
  'paths.ownerClaim',
  'paths.phoneRelation',
  'paths.driveInsights',
  'paths.serviceCards',
  'paths.supportTickets',
  'models.suv',
  'models.sedan',
  'route.source',
  'route.ownerField',
  'bluetooth.namePrefix',
  'bluetooth.service',
  'bluetooth.command',
  'bluetooth.status',
];

/// İsteğe bağlı alanlar ve eksik olduklarında kapanan özellik.
const List<(List<String>, String)> _optional = [
  (['hosts.support', 'paths.supportTickets'], 'destek kayıtları çalışmaz'),
  (['paths.driveInsights'], 'sürüş içgörüleri çalışmaz'),
  (['paths.serviceCards'], 'servis kartları çalışmaz'),
  (
    [
      'bluetooth.namePrefix',
      'bluetooth.service',
      'bluetooth.command',
      'bluetooth.status',
    ],
    'dijital anahtar çalışmaz',
  ),
  (['headers'], 'ek istek başlığı gönderilmez'),
];

Object? _value(Map<dynamic, dynamic> json, String field) {
  final dot = field.indexOf('.');
  if (dot < 0) return json[field];
  final section = json[field.substring(0, dot)];
  return section is Map ? section[field.substring(dot + 1)] : null;
}

bool _filled(Object? v) => switch (v) {
  null => false,
  String() => v.trim().isNotEmpty,
  Map() => v.isNotEmpty,
  _ => true,
};

/// docs/api-ornek.json içindeki gibi doldurulmamış yer tutucu mu?
bool _placeholder(String field, Object? value) {
  if (value is! String || field == 'name') return false;
  final v = value.toLowerCase();
  if (RegExp(r'(^|[^a-z])(example|buraya|degistir|değiştir)([^a-z]|$)')
      .hasMatch(v)) {
    return true;
  }
  if (RegExp(r'\.(invalid|test|example)(?=[:/]|$)').hasMatch(v)) return true;
  if (field.startsWith('models.')) return v == 'modelx' || v == 'models';
  if (field.startsWith('bluetooth.')) {
    return v.startsWith('00000000-0000-4000-8000-');
  }
  return false;
}

int apiFilledFieldCount(Map<dynamic, dynamic> json) =>
    kApiFieldNames.where((f) => _filled(_value(json, f))).length;

/// Kabul edilmiş bir dosyanın günlük satırları.
List<String> apiFileReport(Map<dynamic, dynamic> json) {
  final lines = <String>[
    '${apiFilledFieldCount(json)}/${kApiFieldNames.length} alan dolu',
  ];
  for (final (fields, effect) in _optional) {
    final missing = [
      for (final f in fields)
        if (!_filled(_value(json, f))) f,
    ];
    if (missing.isNotEmpty) {
      lines.add('eksik: ${missing.join(', ')} → $effect');
    }
  }
  final samples = [
    for (final f in kApiFieldNames)
      if (_placeholder(f, _value(json, f))) f,
  ];
  // Süzgecin satır sınırını aşmasın diye parça parça yazılır.
  for (var i = 0; i < samples.length; i += 8) {
    final part = samples.skip(i).take(8).join(', ');
    lines.add('örnek değerle duran alanlar: $part');
  }
  return lines;
}
