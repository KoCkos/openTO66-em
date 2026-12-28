// Bağlanırken telefonun Bluetooth kütüphanesinden ne istendiği. Radyo YOK.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/ble/ble.dart';
import 'package:opento66/src/ble/reactive_ble_transport.dart';
import 'package:opento66/src/core/app_config.dart';

class _FakeBle implements FlutterReactiveBle {
  Map<Uuid, List<Uuid>>? requested;
  int fullDiscoveries = 0;

  /// Doluysa bağlantı bu akışı verir.
  Stream<ConnectionStateUpdate>? updates;

  List<DiscoveredDevice> found = [];
  int connects = 0;
  Duration? askedTimeout;
  final radio = StreamController<BleStatus>.broadcast();

  @override
  Stream<BleStatus> get statusStream => radio.stream;

  @override
  Stream<DiscoveredDevice> scanForDevices({
    required List<Uuid> withServices,
    ScanMode scanMode = ScanMode.balanced,
    bool requireLocationServicesEnabled = true,
  }) => Stream.fromIterable(found);

  @override
  Stream<ConnectionStateUpdate> connectToDevice({
    required String id,
    Map<Uuid, List<Uuid>>? servicesWithCharacteristicsToDiscover,
    Duration? connectionTimeout,
  }) {
    requested = servicesWithCharacteristicsToDiscover;
    connects++;
    askedTimeout = connectionTimeout;
    if (updates case final u?) return u;
    return Stream.value(
      ConnectionStateUpdate(
        deviceId: id,
        connectionState: DeviceConnectionState.connected,
        failure: null,
      ),
    );
  }

  @override
  Future<void> requestConnectionPriority({
    required String deviceId,
    required ConnectionPriority priority,
  }) async {}

  @override
  Future<void> discoverAllServices(String deviceId) async => fullDiscoveries++;

  @override
  Future<List<Service>> getDiscoveredServices(String deviceId) async => [];

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// iOS'un verdiği biçimde kopma. Metin telefonun dilindedir.
ConnectionStateUpdate _dropped(int code) => ConnectionStateUpdate(
  deviceId: 'AA',
  connectionState: DeviceConnectionState.disconnected,
  failure: GenericFailure(
    code: ConnectionError.failedToConnect,
    message: 'Error Domain=CBErrorDomain Code=$code "Yerel dilde bir metin."',
  ),
);

const _up = ConnectionStateUpdate(
  deviceId: 'AA',
  connectionState: DeviceConnectionState.connected,
  failure: null,
);

DiscoveredDevice _device(String id, String name, {bool service = false}) =>
    DiscoveredDevice(
      id: id,
      name: name,
      serviceData: const {},
      manufacturerData: Uint8List(0),
      rssi: -50,
      serviceUuids: [if (service) Uuid.parse(BleGatt.serviceUuid)],
    );

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('tarama addan ya da servisten tanır ve sayar', () async {
    final ble = _FakeBle()
      ..found = [
        _device('ad', '${BleGatt.devicePrefix.trimRight()} 1'),
        _device('servis', 'Bambaska', service: true),
        _device('adsiz-servis', '', service: true),
        _device('adsiz', ''),
        _device('yabanci', 'Kulaklik'),
        _device('yabanci', 'Kulaklik'),
      ];
    final stats = BleScanStats();
    final results = await ReactiveBleTransport(injected: ble)
        .scan(stats: stats)
        .toList();
    expect(results.map((r) => r.deviceId), ['ad', 'servis', 'adsiz-servis']);
    expect(results.last.name, isEmpty);
    expect(stats.seen, hasLength(5));
    expect(stats.named, hasLength(3));
    expect(stats.byName, {'ad'});
    expect(stats.byService, {'servis', 'adsiz-servis'});
  });

  group('kopma nedeni', () {
    test('aracın sildiği eşleşme ayrı bir hatadır, yeniden denenmez', () async {
      final ble = _FakeBle()..updates = Stream.value(_dropped(14));
      await expectLater(
        ReactiveBleTransport(injected: ble).connect('AA'),
        throwsA(
          isA<BlePairingLostException>().having(
            (e) => e.retryable,
            'retryable',
            isFalse,
          ),
        ),
      );
    });

    test('diğer kopmalar geçici sayılır', () async {
      for (final code in [6, 7, 140]) {
        final ble = _FakeBle()..updates = Stream.value(_dropped(code));
        await expectLater(
          ReactiveBleTransport(injected: ble).connect('AA'),
          throwsA(
            isA<BleTransportException>()
                .having(
                  (e) => e is BlePairingLostException,
                  'silinmiş',
                  isFalse,
                )
                .having((e) => e.retryable, 'retryable', isTrue),
          ),
          reason: '$code',
        );
      }
    });

    test(
      'bağlandıktan sonra kopunca neden, kopma bilgisinden önce gelir',
      () async {
        final updates = StreamController<ConnectionStateUpdate>();
        addTearDown(updates.close);
        final transport = ReactiveBleTransport(
          injected: _FakeBle()..updates = updates.stream,
        );
        updates.add(_up);
        await transport.connect('AA');
        final seen = <Object>[];
        transport.linkState.listen(seen.add, onError: seen.add);
        updates.add(_dropped(14));
        await pumpEventQueue();
        expect(seen, [
          isA<BlePairingLostException>(),
          BleLinkState.disconnected,
        ]);
      },
    );
  });

  for (final (platform, full) in [
    (TargetPlatform.iOS, 0),
    (TargetPlatform.android, 1),
  ]) {
    test('${platform.name}: bütün servisler $full kez taranır', () async {
      debugDefaultTargetPlatformOverride = platform;
      final ble = _FakeBle();
      final transport = ReactiveBleTransport(injected: ble);
      await transport.connect('AA');
      if (platform == TargetPlatform.iOS) {
        expect(ble.requested?.keys, [Uuid.parse(BleGatt.serviceUuid)]);
        expect(
          ble.requested?.values.single,
          hasLength(SmartAccessChar.values.length),
        );
      } else {
        expect(ble.requested, isNull);
      }
      // Servis yoksa bağlantı yine baştan reddedilir.
      await expectLater(
        transport.discoverServices(),
        throwsA(isA<BleTransportException>()),
      );
      expect(ble.fullDiscoveries, full);
    });
  }

  group('süresiz bekleme', () {
    late _FakeBle ble;
    late StreamController<ConnectionStateUpdate> updates;
    late ReactiveBleTransport transport;

    setUp(() {
      ble = _FakeBle();
      updates = StreamController<ConnectionStateUpdate>.broadcast();
      ble.updates = updates.stream;
      transport = ReactiveBleTransport(injected: ble);
    });

    test(
      'süre sınırı vermez; sonraki connect kurulu bağlantıyı kullanır',
      () async {
        final waiting = transport.waitFor('AA');
        await pumpEventQueue();
        expect(ble.askedTimeout, isNull);
        updates.add(_up);
        await waiting;
        await transport.connect('AA');
        expect(ble.connects, 1);
      },
    );

    test(
      'disconnect ve Bluetooth kapanması beklemeyi hatayla bitirir',
      () async {
        for (final cancel in <void Function()>[
          () => transport.disconnect(),
          () => ble.radio.add(BleStatus.poweredOff),
        ]) {
          final waiting = expectLater(
            transport.waitFor('AA'),
            throwsA(isA<BleTransportException>()),
          );
          await pumpEventQueue();
          cancel();
          await waiting;
        }
      },
    );
  });
}
