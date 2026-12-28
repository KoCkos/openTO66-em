import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/diag/diag_log.dart';

/// Hepsi uydurma; günlükte hiçbiri görünmemeli.
const _secrets = <String>[
  'eyJhbGciOiJSUzI1NiJ9.eyJzdWIiOiJzYWh0ZSJ9.c2FodGVpbXph',
  'sahte-erisim-jetonu',
  'sahte-yenileme-jetonu',
  'SahteSifre!9',
  'oauthkodu123',
  'sahte-istemci',
  'api.gizli-sunucu.example.com',
  'ic-sunucu',
  '192.168.44.7',
  '2001:db8:85a3::8a2e:370:7334',
  'ZZZTEST00X0000001',
  'deneme.kisi@example.org',
  '+90 555 000 11 22',
  '05550001122',
  '7f3c2a10-9b4d-4e8f-a1c2-0d9e8f7a6b5c',
  '9988776655',
  'AA:BB:CC:DD:EE:FF',
  'Deniz Deneme',
  'CAR-AB12CD34EF56',
  'MIIBsahteSertifikaGovdesi',
  'gizli-json-degeri',
];

const _events = <String>[
  'Authorization: Bearer eyJhbGciOiJSUzI1NiJ9.eyJzdWIiOiJzYWh0ZSJ9.c2FodGVpbXph',
  'access_token=sahte-erisim-jetonu&refresh_token: sahte-yenileme-jetonu',
  'password=SahteSifre!9 code=oauthkodu123 client_id=sahte-istemci',
  'GET https://api.gizli-sunucu.example.com/v1/x?vin=ZZZTEST00X0000001 hata',
  'http://kullanici:SahteSifre!9@ic-sunucu:8443/yol',
  'SocketException: api.gizli-sunucu.example.com 192.168.44.7:443',
  'adres 2001:db8:85a3::8a2e:370:7334',
  'araç ZZZTEST00X0000001 için',
  'e-posta deneme.kisi@example.org telefon +90 555 000 11 22 / 05550001122',
  'accountId: 7f3c2a10-9b4d-4e8f-a1c2-0d9e8f7a6b5c truId=9988776655',
  'hesap 9988776655',
  'cihaz AA:BB:CC:DD:EE:FF',
  'name: Deniz Deneme, deviceName=CAR-AB12CD34EF56',
  '{"firstName": "Deniz Deneme"}',
  'cihaz CAR-AB12CD34EF56 bulundu',
  '-----BEGIN CERTIFICATE----- MIIBsahteSertifikaGovdesi -----END CERTIFICATE-----',
  'yanıt: {"alan":"gizli-json-degeri","ic":{"a":1}}',
  'kesik yanıt [{"alan":"gizli-json-degeri',
];

void main() {
  test('sahte sır ve kimlikler günlük çıktısında yer almaz', () async {
    final dir = await Directory.systemTemp.createTemp('diag');
    addTearDown(() => dir.delete(recursive: true));
    final log = DiagLog();
    await log.attach(dir);
    for (final e in _events) {
      log.add('TEST', e);
    }
    await log.flush();

    final outputs = [
      log.export(environment: const ['Uygulama: 0']),
      await File('${dir.path}/diag.log').readAsString(),
    ];
    for (final out in outputs) {
      for (final secret in _secrets) {
        expect(out, isNot(contains(secret)), reason: secret);
      }
    }
    expect(outputs.first, contains('https://<host>/v1/x'));
  });

  test('tanı için gereken metinler aynen kalır', () {
    for (final message in const [
      'durum: negotiatingMtu',
      '0x2 FAILED: Araç ACK (0x12) göndermedi; sonuç BELİRSİZ.',
      'warning: Bağlantı denemesi 1/3 başarısız: Bağlantı zaman aşımı. 2 sn sonra',
      'GET → HTTP 503',
      'hata: CLIMATE_TIMEOUT',
      'komut gönderiliyor: aç 22°',
      'bağlantı failedToConnect hatası durum 133',
      'StateError package:opento66/src/ui/settings_screen.dart:12',
    ]) {
      expect(sanitizeDiagText(message), message);
    }
  });

  test('yakalanmamış hatanın metni yazılmaz', () {
    final text = describeError(
      StateError('jeton sahte-erisim-jetonu'),
      StackTrace.fromString(
        '#0 A.b (package:opento66/src/ble/ble.dart:3:1)\n#1 c (dart:async)',
      ),
    );
    expect(text, 'StateError package:opento66/src/ble/ble.dart:3');
  });

  test('halka tampon eskileri düşürür, yeniden açılışta korunur', () async {
    final dir = await Directory.systemTemp.createTemp('diag');
    addTearDown(() => dir.delete(recursive: true));
    final first = DiagLog(capacity: 3);
    await first.attach(dir);
    for (var i = 0; i < 5; i++) {
      first.add('T', 'olay $i');
    }
    await first.flush();

    final second = DiagLog(capacity: 3);
    second.add('T', 'yeni');
    await second.attach(dir);
    await second.flush();
    expect(second.lines.map((l) => l.split('] ').last), [
      'olay 3',
      'olay 4',
      'yeni',
    ]);

    await second.clear();
    expect(second.lines, isEmpty);
    expect(await File('${dir.path}/diag.log').readAsString(), isEmpty);
  });

  test('dosya adı tarih ve saat içerir', () {
    expect(
      diagFileName(DateTime(2027, 1, 2, 3, 4, 5)),
      'opento66-gunluk-20270102-030405.txt',
    );
  });

  test('sürüm pubspec.yaml ile aynı', () {
    expect(
      File('pubspec.yaml').readAsStringSync(),
      contains('version: $kDiagAppVersion'),
    );
  });

  test('Apple hata metninden yalnız alan ve kod alınır', () {
    expect(
      appleErrorCodes(
        'Error Domain=CBErrorDomain Code=6 "Adlı cihaz" '
        'Error Domain=CBATTErrorDomain Code=15 AA:BB:CC:DD:EE:FF',
      ),
      ' CBErrorDomain kod 6, CBATTErrorDomain kod 15',
    );
    expect(appleErrorCodes('NSPOSIXErrorDomain Code=2 "x"'), '');
    expect(appleErrorCodes(null), '');
    // Süzgeçten bozulmadan geçer.
    expect(sanitizeDiagText('CBErrorDomain kod 14'), 'CBErrorDomain kod 14');
  });
}
