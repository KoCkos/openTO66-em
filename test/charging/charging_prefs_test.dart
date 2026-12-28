// ChargingPrefs (hedef %, elektrik fiyatı) + salt okunur güvenlik taraması.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:opento66/src/charging/charge_format.dart';
import 'package:opento66/src/charging/charge_session_store.dart';
import 'package:opento66/src/charging/charging_prefs.dart';

void main() {
  group('ChargingPrefs', () {
    test('varsayılan: hedef %100, fiyat yok', () {
      final n = ChargingPrefsNotifier(null);
      expect(n.state.targetPercent, 100);
      expect(n.state.pricePerKwh, isNull);
    });

    test('hedef 50–100 arası her tam yüzde; sınır dışı yok sayılır', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final n = ChargingPrefsNotifier(prefs);
      for (final v in [50, 95, 100]) {
        await n.setTarget(v);
        expect(n.state.targetPercent, v);
        expect(ChargingPrefsNotifier(prefs).state.targetPercent, v);
      }
      await n.setTarget(95);
      for (final v in [49, 101, 0, -5]) {
        await n.setTarget(v);
        expect(n.state.targetPercent, 95);
      }
    });

    test('eski 80/90/100 değerleri korunur; bozuk saklı değer → 100', () async {
      for (final (stored, expected) in [
        (80, 80),
        (90, 90),
        (100, 100),
        (95, 95),
        (49, 100),
        (101, 100),
        (-1, 100),
      ]) {
        SharedPreferences.setMockInitialValues({
          ChargePrefKeys.targetPercent: stored,
        });
        final prefs = await SharedPreferences.getInstance();
        expect(ChargingPrefsNotifier(prefs).state.targetPercent, expected);
      }
    });

    test('yönelme eki her hedefte doğru', () {
      expect([80, 90, 95, 96, 99, 100].map((v) => "$v'${fmtDative(v)}"), [
        "80'e",
        "90'a",
        "95'e",
        "96'ya",
        "99'a",
        "100'e",
      ]);
    });

    test('hedef kalıcıdır', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final n = ChargingPrefsNotifier(prefs);
      await n.setTarget(80);
      expect(n.state.targetPercent, 80);
      await n.setTarget(45); // geçersiz → yok sayılır
      expect(n.state.targetPercent, 80);
      expect(ChargingPrefsNotifier(prefs).state.targetPercent, 80);
    });

    test('fiyat kaydedilir, geçersiz/0 temizler', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final n = ChargingPrefsNotifier(prefs);
      await n.setPrices(4.5, null);
      expect(n.state.pricePerKwh, 4.5);
      expect(ChargingPrefsNotifier(prefs).state.pricePerKwh, 4.5);
      await n.setTarget(90);
      expect(n.state.pricePerKwh, 4.5, reason: 'hedef değişimi fiyatı silmez');
      await n.setPrices(0, null);
      expect(n.state.pricePerKwh, isNull);
      expect(ChargingPrefsNotifier(prefs).state.pricePerKwh, isNull);
      await n.setPrices(double.nan, null);
      expect(n.state.pricePerKwh, isNull);
    });

    test('hızlı şarj fiyatı ayrı saklanır, hedef değişince silinmez', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final n = ChargingPrefsNotifier(prefs);
      await n.setPrices(4.5, 12.9);
      await n.setTarget(80);
      final read = ChargingPrefsNotifier(prefs).state;
      expect(read.pricePerKwh, 4.5);
      expect(read.dcPricePerKwh, 12.9);
      await n.setPrices(4.5, null);
      expect(ChargingPrefsNotifier(prefs).state.dcPricePerKwh, isNull);
    });

    test(
      'AC gücü: varsayılan 11, 22 saklanır, başka değer yok sayılır',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final n = ChargingPrefsNotifier(prefs);
        expect(n.state.acKw, 11);
        await n.setAcKw(22);
        await n.setAcKw(50);
        await n.setPrices(4.5, 12.9);
        await n.setTarget(80);
        final read = ChargingPrefsNotifier(prefs).state;
        expect(read.acKw, 22);
        expect(read.dcPricePerKwh, 12.9);
      },
    );

    test('parsePrice: virgül/nokta, geçersiz → null', () {
      expect(parsePrice('4,50'), 4.5);
      expect(parsePrice(' 4.5 '), 4.5);
      expect(parsePrice(''), isNull);
      expect(parsePrice('abc'), isNull);
      expect(parsePrice('-3'), isNull);
      expect(parsePrice('0'), isNull);
      expect(parsePrice('5000'), isNull);
    });
  });

  group('biçimleme', () {
    test('süre / kW / kWh / km', () {
      expect(fmtDuration(const Duration(hours: 3, minutes: 40)), '3 sa 40 dk');
      expect(fmtDuration(const Duration(hours: 2)), '2 sa');
      expect(fmtDuration(const Duration(minutes: 46)), '46 dk');
      expect(fmtDuration(const Duration(seconds: 20)), '1 dk');
      expect(fmtDuration(Duration.zero), '0 dk');
      expect(fmtDuration(null), '—');
      expect(fmtKw(11.24), '11,2 kW');
      expect(fmtKwh(8.4, signed: true), '+8,4 kWh');
      expect(fmtKmDelta(26.6), '+27 km');
      expect(fmtClock(DateTime(2026, 1, 1, 9, 5)), '09:05');
    });

    test('gün + saat', () {
      final now = DateTime(2026, 12, 21, 20);
      expect(
        fmtDayTime(DateTime(2026, 12, 21, 18, 40), now: now),
        'bugün 18:40',
      );
      expect(fmtDayTime(DateTime(2026, 12, 20, 18, 40), now: now), 'dün 18:40');
      expect(
        fmtDayTime(DateTime(2026, 12, 14, 7, 5), now: now),
        '14 Ara 07:05',
      );
    });
  });

  group('SALT OKUNUR: şarj kodunda komut/POST/ağ yazma yok', () {
    final files = <File>[
      ...Directory('lib/src/charging')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart')),
      File('lib/src/ui/charging_screen.dart'),
      File('lib/src/ui/charging_card.dart'),
      File('lib/src/ui/charging_refresh_host.dart'),
      File('lib/src/widgets/charge_ring.dart'),
      File('lib/src/widgets/charge_chart.dart'),
    ];

    test('dosyalar bulundu', () {
      expect(files.length, greaterThanOrEqualTo(10));
      for (final f in files) {
        expect(f.existsSync(), isTrue, reason: f.path);
      }
    });

    test('POST/PUT/komut/BLE/bayrak/ağ istemcisi referansı yok', () {
      final banned = RegExp(
        r'postJson|\.post\(|\.put\(|\.patch\(|\.delete\(|api_client|'
        r'package:http|ble_transport|smart_access|feature_flags|'
        r'sendCommand|ConfirmCommand|\bprint\(|debugPrint|\blog\(|developer\.log',
      );
      for (final f in files) {
        final text = f.readAsStringSync();
        expect(
          banned.hasMatch(text),
          isFalse,
          reason: '${f.path}: ${banned.firstMatch(text)?.group(0)}',
        );
      }
    });

    test('ekran metinlerinde Stop/Durdur/Başlat yok', () {
      final ui = files.where((f) => f.path.contains('ui'));
      final banned = RegExp('Stop|Durdur|durdur|Başlat\\b');
      for (final f in ui) {
        final text = f.readAsStringSync();
        // Yorum satırları hariç tut.
        final code = text
            .split('\n')
            .where((l) => !l.trimLeft().startsWith('//'))
            .join('\n');
        expect(banned.hasMatch(code), isFalse, reason: f.path);
      }
    });

    test('saklama anahtarları hassas alan adı içermez', () {
      for (final k in [
        ChargePrefKeys.samples,
        ChargePrefKeys.sessions,
        ChargePrefKeys.targetPercent,
        ChargePrefKeys.pricePerKwh,
      ]) {
        expect(k, startsWith('charging.'));
        expect(k, isNot(matches(RegExp('vin|plate|token|location'))));
      }
    });
  });
}
