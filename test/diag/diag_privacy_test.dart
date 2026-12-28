import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opento66/src/auth/auth_controller.dart';
import 'package:opento66/src/auth/oauth_browser.dart';
import 'package:opento66/src/auth/token_endpoint.dart';
import 'package:opento66/src/auth/token_store.dart';
import 'package:opento66/src/cloud/api_client.dart';
import 'package:opento66/src/cloud/vehicle_service.dart';
import 'package:opento66/src/core/api_fields.dart';
import 'package:opento66/src/core/api_profile.dart';
import 'package:opento66/src/diag/diag_log.dart';
import 'package:opento66/src/diag/diag_platform.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Hepsi uydurma; günlükte hiçbiri görünmemeli.
const _vin = 'ZZZTEST00X0000001';
const _token = 'sahte-jeton-qqwwee';
const _plate = '34 ZZT 123';
const _coordinate = '41.012345';

Map<String, dynamic> _json() {
  final json = jsonDecode(
    File('docs/api-ornek.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  (json['auth'] as Map<String, dynamic>).addAll({
    'authorizeEndpoint': 'https://giris.zzgizlihost.com/kapi-bir/yetki',
    'tokenEndpoint': 'https://giris.zzgizlihost.com/kapi-bir/anahtar',
    'clientId': 'zzistemcikimligi',
  });
  (json['hosts'] as Map<String, dynamic>).addAll({
    'vehicle': 'https://arac.zzgizlihost.com',
    'navigation': 'https://yol.zzgizlihost.com:9443',
    'climate': 'iklim.zzgizlihost.com',
    'support': 'https://destek.zzgizlihost.com',
  });
  json['headers'] = {'x-app-build-number': 'zzbaslikdegeri'};
  (json['paths'] as Map<String, dynamic>).addAll({
    'vehicleInfo': '/zzkok/aracbilgisi',
    'configuration': '/zzkok/ayarlarimiz',
    'vehicleList': '/zzkok/araclistesi',
    'driveBase': '/zzkok/surusler',
    'driveWeekly': 'zzhaftalik',
  });
  return json;
}

const _forbidden = [
  'zzgizlihost',
  'zzistemcikimligi',
  'zzbaslikdegeri',
  'zzkok',
  'aracbilgisi',
  'ayarlarimiz',
  'araclistesi',
  'surusler',
  'zzhaftalik',
  'kapi-bir',
  _vin,
  _token,
  _plate,
  _coordinate,
];

String _export() => DiagLog.instance.export(environment: const []);

ApiClient _api(MockClientHandler handler, {Duration? timeout}) => ApiClient(
  tokenProvider: () async => _token,
  timeout: timeout ?? const Duration(seconds: 5),
  httpClient: MockClient(handler),
);

Future<void> _call(ApiClient api, {String? base, String? path}) async {
  try {
    await api.getJson(
      base ?? ApiProfile.require.vehicleHost,
      path ?? ApiProfile.require.path(ApiPath.vehicleInfo),
      query: {'vin': _vin},
    );
  } on ApiException {
    // Beklenen.
  }
}

class _CancelBrowser implements AuthBrowser {
  @override
  Future<Uri> authorize(Uri authorizeUrl, {String? callbackScheme}) async =>
      throw const AuthCancelledException();
}

class _ReplyBrowser implements AuthBrowser {
  _ReplyBrowser(this.reply);
  final String reply;

  @override
  Future<Uri> authorize(Uri authorizeUrl, {String? callbackScheme}) async =>
      Uri.parse(reply);
}

void main() {
  late ApiProfile sample;

  setUp(() async {
    sample = ApiProfile.active!;
    ApiProfile.active = ApiProfile.parse(jsonEncode(_json()));
    await DiagLog.instance.clear();
  });
  tearDown(() => ApiProfile.active = sample);

  test('şema listesi ApiPath ile aynı', () {
    expect(kApiFieldNames.where((f) => f.startsWith('paths.')), [
      for (final p in ApiPath.values) 'paths.${p.name}',
    ]);
  });

  test('istek adı yalnız alan adlarından oluşur', () {
    final p = ApiProfile.require;
    String name(String base, String path) => describeApiCall(p, base, path);
    final info = p.path(ApiPath.vehicleInfo);
    final drive = p.path(ApiPath.driveBase);
    expect(name(p.vehicleHost, info), 'hosts.vehicle paths.vehicleInfo');
    expect(
      name(p.navigationHost, '$info/abc'),
      'hosts.navigation paths.vehicleInfo/…',
    );
    expect(name(p.vehicleHost, '${info}x'), 'hosts.vehicle bilinmeyen adres');
    expect(
      name(p.vehicleHost, '$drive/$_vin/zzhaftalik'),
      'hosts.vehicle paths.driveBase/…/paths.driveWeekly',
    );
    expect(
      name(p.vehicleHost, '$drive/$_vin/trips/42'),
      'hosts.vehicle paths.driveBase/…/paths.driveJourneys/…',
    );
    expect(name('https://baska.example.org', '/y'), 'bilinmeyen adres');
    expect(describeApiCall(null, p.vehicleHost, info), 'bilinmeyen adres');
    // Aynı değer iki alanda ise ilki yazılır.
    final json = _json();
    (json['paths'] as Map)['configuration'] = info;
    expect(
      describeApiCall(ApiProfile.parse(jsonEncode(json)), p.vehicleHost, info),
      'hosts.vehicle paths.vehicleInfo',
    );
  });

  test('süzgeç şema adlarını korur, gerçek adresleri korumaz', () {
    for (final name in kApiFieldNames) {
      expect(sanitizeDiagText('GET $name → 404'), 'GET $name → 404');
    }
    expect(
      sanitizeDiagText('hosts.vehicle paths.driveBase/…/paths.driveWeekly.'),
      'hosts.vehicle paths.driveBase/…/paths.driveWeekly.',
    );
    for (final real in [
      'api.vehicle.com',
      'hosts.vehicle.com',
      'api.hosts.vehicle',
      'https://paths.route/x',
      'hosts.vehicle:443',
    ]) {
      expect(sanitizeDiagText(real), contains('<host>'), reason: real);
    }
    expect(
      sanitizeDiagText('auth.clientId: zzgizli'),
      isNot(contains('zzgizli')),
    );
    expect(sanitizeDiagText('durum VehStat_DeepSleep'), contains('DeepSleep'));
    for (final code in [
      'invalid_grant',
      'invalid_client',
      'unsupported_grant_type',
      'unauthorized_client',
    ]) {
      expect(sanitizeDiagText(code), code);
    }
  });

  test('hiçbir değer sızmaz, alan adları yazılır', () async {
    final p = ApiProfile.require;
    final values = [
      p.vehicleHost,
      p.tokenEndpoint,
      p.clientId,
      p.headers.values.first,
      p.path(ApiPath.vehicleInfo),
      'zzkok',
      'aracbilgisi',
      _vin,
      _token,
    ].join(' ');
    final body = 'Kayıt yok: $values "$_plate" $_plate $_coordinate';

    await _call(_api((r) async => http.Response('{"a":1}', 200)));
    for (final status in [401, 404, 500]) {
      await _call(
        _api(
          (r) async => http.Response.bytes(
            utf8.encode(jsonEncode({'message': body, 'path': body})),
            status,
          ),
        ),
      );
    }
    await _call(_api((r) async => http.Response.bytes(utf8.encode(body), 502)));
    await _call(
      _api(
        (r) async => http.Response.bytes(
          utf8.encode('<html>$body</html>'),
          200,
          headers: {'content-type': 'text/html; charset=utf-8'},
        ),
      ),
    );
    await _call(
      _api((r) async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        return http.Response('{}', 200);
      }, timeout: const Duration(milliseconds: 10)),
    );
    await _call(
      _api(
        (r) async => throw SocketException(
          'Failed host lookup: ${r.url.host}',
          osError: const OSError('x', 7),
        ),
      ),
    );
    await _call(
      _api(
        (r) async => throw SocketException(
          'x ${r.url}',
          osError: const OSError('x', 111),
        ),
      ),
    );
    await _call(_api((r) async => throw HandshakeException('${r.url}')));
    await _call(_api((r) async => throw http.ClientException('${r.url}')));
    await _call(
      _api((r) async => http.Response('', 404)),
      base: 'https://baska.zzgizlihost.com',
      path: '/zzkok/yok',
    );

    final bad = _json();
    (bad['paths'] as Map)['route'] = 'zzkok/$_token';
    expect(
      () => ApiProfile.fromBytes(utf8.encode(jsonEncode(bad))),
      throwsA(isA<ApiProfileFormatException>()),
    );
    logApiFile(p, 'içe aktarıldı');

    final out = _export();
    for (final value in _forbidden) {
      expect(out, isNot(contains(value)), reason: '$value\n$out');
    }
    for (final text in [
      'GET hosts.vehicle paths.vehicleInfo → HTTP 200 (',
      'HTTP 401',
      'API dosyasındaki bu yol yanlış olabilir',
      'sunucu: Kayıt yok',
      'içerik: text/html',
      'JSON çözümlenemedi',
      'zaman aşımı',
      'DNS bulunamadı',
      'bağlantı reddedildi',
      'TLS',
      'bilinmeyen adres',
      'paths.route alanı eksik veya hatalı',
      'içe aktarıldı,',
    ]) {
      expect(out, contains(text), reason: out);
    }
  });

  test('API dosyası raporu alan adlarını söyler', () {
    final json = _json();
    (json['hosts'] as Map).remove('support');
    (json['paths'] as Map).remove('supportTickets');
    json.remove('bluetooth');
    final lines = apiFileReport(json);
    expect(lines.first, '40/46 alan dolu');
    expect(
      lines,
      contains(
        'eksik: hosts.support, paths.supportTickets → '
        'destek kayıtları çalışmaz',
      ),
    );
    expect(lines.join('\n'), contains('dijital anahtar çalışmaz'));
    final sampleLines = apiFileReport(
      jsonDecode(File('docs/api-ornek.json').readAsStringSync()) as Map,
    ).join('\n');
    expect(sampleLines, contains('hosts.vehicle'));
    expect(sampleLines, contains('auth.clientId'));
    expect(sampleLines, contains('bluetooth.service'));
    expect(sampleLines, isNot(contains('example')));
    for (final line in sampleLines.split('\n')) {
      expect(sanitizeDiagText(line), line);
    }
  });

  test('kayıtlı dosya açılışta yazılır', () async {
    SharedPreferences.setMockInitialValues({
      ApiProfileStore.key: jsonEncode(_json()),
    });
    ApiProfileStore(await SharedPreferences.getInstance()).load();
    expect(_export(), contains('[API DOSYASI] kayıtlı, '));
  });

  test('giriş aşamaları yazılır', () async {
    Future<void> login(AuthBrowser browser) async {
      final c = AuthController(
        store: InMemoryTokenStore(),
        endpoint: HttpTokenEndpoint(),
        browser: browser,
      );
      await c.login();
    }

    await login(_CancelBrowser());
    await login(_ReplyBrowser('superapp://x?error=access_denied'));
    await login(_ReplyBrowser('superapp://x?error=zzkok'));
    await login(_ReplyBrowser('superapp://x?state=yanlis&code=zzkok'));
    for (final (status, error) in [
      (400, 'invalid_client'),
      (404, 'zzkok'),
      (200, null),
    ]) {
      final endpoint = HttpTokenEndpoint(
        client: MockClient(
          (r) async => http.Response(
            jsonEncode(
              error == null ? {'access_token': _token} : {'error': error},
            ),
            status,
          ),
        ),
      );
      try {
        await endpoint.exchangeCode(code: 'zzkok', codeVerifier: 'v');
      } on TokenEndpointException {
        // Beklenen.
      }
    }
    final out = _export();
    for (final text in [
      'giriş sayfası açılıyor (auth.authorizeEndpoint)',
      'kullanıcı vazgeçti',
      'hata döndürdü: access_denied',
      'hata döndürdü: bilinmeyen hata kodu',
      'state uyuşmuyor',
      '(auth.tokenEndpoint) → HTTP 400, invalid_client',
      '→ HTTP 404, bilinmeyen hata kodu',
      '→ HTTP 200, başarılı',
    ]) {
      expect(out, contains(text), reason: out);
    }
    for (final value in _forbidden) {
      expect(out, isNot(contains(value)), reason: value);
    }
  });

  test('araç verisi satırı yalnız yaş ve bilinen durum', () {
    final now = DateTime.utc(2027, 1, 1, 12);
    Map<String, dynamic> info(String status) => {
      'telemetry': {
        'updatedOn': '2027-01-01T11:18:00Z',
        'vehicleStatus': {
          'content': {
            'vehicleStat': {'vehicleStatusValueEnum': status},
          },
        },
      },
    };
    expect(
      describeVehicleData(info('VehStat_DeepSleep'), now),
      'veri 42 dk önce, durum VehStat_DeepSleep',
    );
    expect(
      describeVehicleData(info('zzkok'), now),
      'veri 42 dk önce, durum bilinmeyen',
    );
    expect(describeVehicleData(null, now), 'veri gelmedi');
  });

  test('aynı ileti tek satırda sayılır, yazmalar biriktirilir', () async {
    final dir = await Directory.systemTemp.createTemp('diag');
    addTearDown(() => dir.delete(recursive: true));
    final log = DiagLog(saveDelay: const Duration(hours: 1));
    await log.attach(dir);
    log
      ..add('T', 'a')
      ..add('T', 'a')
      ..add('T', 'a')
      ..add('T', 'b');
    for (var i = 0; i < 50; i++) {
      log.add('T', 'olay $i');
    }
    expect(log.writeCount, 0);
    await log.flush();
    expect(log.writeCount, 1);
    final saved = await File('${dir.path}/diag.log').readAsString();
    expect(saved.split('\n'), hasLength(52));
    expect(saved.split('\n').first, endsWith('[T] a (3 kez)'));
    expect(DiagLog().capacity, 1500);
  });

  test('gecikme dolunca kendiliğinden yazılır', () async {
    final dir = await Directory.systemTemp.createTemp('diag');
    addTearDown(() => dir.delete(recursive: true));
    final log = DiagLog(saveDelay: const Duration(milliseconds: 20));
    await log.attach(dir);
    log.add('T', 'a');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await log.flush();
    expect(log.writeCount, 1);
  });

  test('arka plan ve öne dönüş yazılır', () {
    final log = DiagLog();
    DiagLifecycleObserver(log)
      ..didChangeAppLifecycleState(AppLifecycleState.resumed)
      ..didChangeAppLifecycleState(AppLifecycleState.paused)
      ..didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(log.lines.map((l) => l.split('] ').last), [
      'arka plana geçti',
      'öne geldi',
    ]);
  });

  test('paylaşım dosyası yazılır, eskisi silinir', () async {
    final temp = await Directory.systemTemp.createTemp('diag');
    addTearDown(() => temp.delete(recursive: true));
    final old = await writeDiagShareFile(temp, 'eski.txt', '1');
    final file = await writeDiagShareFile(temp, 'yeni.txt', 'içerik');
    expect(await old.exists(), isFalse);
    expect(file.path, endsWith('diag-paylas/yeni.txt'));
    expect(await file.readAsString(), 'içerik');
  });
}
