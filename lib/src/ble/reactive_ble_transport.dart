/// `flutter_reactive_ble` tabanlı [BleTransport] implementasyonu.
///
/// UYARI: Gerçek cihaz/araç olmadan çalışmaz; CI'da KULLANILMAZ (testler
/// `BleTransport` sahtesini kullanır). Bu dosya yalnızca derlenebilir olmalıdır.
///
/// Platform notları (telefonda gerçek araçla DOĞRULANMADI):
///  * Android: MTU 247 `requestMtu` ile istenir. 0x21'in ilk bloğu 247 baytlık
///    GATT değeridir (8 başlık + 239) ve ATT MTU-3 = 244'ü aşar; resmi uygulama
///    bunu Prepare/Execute Write ile yazdı. `writeCharacteristicWithResponse`
///    uzun yazmayı platforma (Android stack / CoreBluetooth) bırakır; davranış
///    telefonda doğrulanmadı. Saatte CoreBluetooth aynı yazmayı gerçek araçta
///    tamamladı.
///  * iOS: MTU pazarlığı yoktur; CoreBluetooth kendi değerini kullanır.
///    `requestMtu` platform değerini döndürür. Bonding/PHY (`isBondedDevice`,
///    `setPreferredPhySettings`) bu taşımanın işi değildir (secure_key modülü).
///  * OS bonding/pairing davranışı HCI kaydında incelenmedi.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';

import '../diag/diag_log.dart';
import '../core/app_config.dart';
import 'ble_errors.dart';
import 'ble_transport.dart';

class ReactiveBleTransport implements BleTransport {
  ReactiveBleTransport({this._injected});

  final FlutterReactiveBle? _injected;

  /// İlk kullanımda başlar: ana ekranın açılması Bluetooth'u (ve iOS izin
  /// penceresini) tetiklemez.
  late final FlutterReactiveBle _ble = _injected ?? FlutterReactiveBle();

  static Uuid get _serviceUuid => Uuid.parse(BleGatt.serviceUuid);

  static bool get _isIos => defaultTargetPlatform == TargetPlatform.iOS;

  /// iOS'un `peerRemovedPairingInformation` hatası. Metni telefonun diline göre
  /// değişir; alan adı ve kod değişmez.
  static final RegExp _peerRemovedPairing = RegExp(r'CBErrorDomain Code=14\b');

  final StreamController<BleLinkState> _link =
      StreamController<BleLinkState>.broadcast();

  StreamSubscription<ConnectionStateUpdate>? _connection;
  String? _deviceId;

  /// Süren bağlantı denemesi; kapatılınca hatayla biter.
  Completer<void>? _pending;

  /// Bağlantı kurulu mu? [waitFor] sonrası [connect] bunu kullanır.
  bool _up = false;

  /// Her kapatmada artar: eski deneme yenisinin bağlantısını kapatmaz.
  int _generation = 0;

  @override
  Stream<BleLinkState> get linkState => _link.stream;

  @override
  Stream<BleScanResult> scan({String? devicePrefix, BleScanStats? stats}) {
    // Taramaya servis filtresi KONMAZ: servis UUID'sinin reklam paketinde yer
    // aldığı doğrulanmadı. Cihaz adı önekiyle ya da (yayınlanıyorsa) servis
    // UUID'siyle tanınır; iOS adı her zaman vermeyebilir.
    final wanted = (devicePrefix ?? BleGatt.devicePrefix).trimRight();
    final service = _serviceUuid;
    return _ble
        .scanForDevices(
          withServices: const <Uuid>[],
          scanMode: ScanMode.lowLatency,
        )
        .where((d) {
          final name = d.name.trimRight();
          final byName = name.isNotEmpty && name.startsWith(wanted);
          final byService = d.serviceUuids.contains(service);
          if (stats != null) {
            stats.seen.add(d.id);
            if (name.isNotEmpty) stats.named.add(d.id);
            if (byName) stats.byName.add(d.id);
            if (byService) stats.byService.add(d.id);
          }
          return byName || byService;
        })
        .map((d) => BleScanResult(deviceId: d.id, name: d.name, rssi: d.rssi));
  }

  @override
  Future<void> connect(
    String deviceId, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    if (_up && _deviceId == deviceId) return;
    await _open(deviceId, timeout);
  }

  @override
  Future<void> waitFor(String deviceId) async {
    if (_up && _deviceId == deviceId) return;
    // Bluetooth kapanırsa bekleme biter; çağıran sonra yeniden kurar.
    final radio = _ble.statusStream.listen((status) {
      if (status == BleStatus.poweredOff) unawaited(_closeConnection());
    });
    try {
      await _open(deviceId, null);
    } finally {
      await radio.cancel();
    }
  }

  /// [timeout] `null` ise süre sınırı yoktur.
  Future<void> _open(String deviceId, Duration? timeout) async {
    await _closeConnection();
    final generation = _generation;
    final connected = Completer<void>();
    connected.future.ignore();
    _pending = connected;
    _deviceId = deviceId;
    _link.add(BleLinkState.connecting);

    _connection = _ble
        .connectToDevice(
          id: deviceId,
          connectionTimeout: timeout,
          // Verilmezse iOS'ta aracın bütün servisleri taranır.
          servicesWithCharacteristicsToDiscover: _isIos
              ? {
                  _serviceUuid: [
                    for (final c in SmartAccessChar.values) Uuid.parse(c.uuid),
                  ],
                }
              : null,
        )
        .listen(
          (update) {
            final failure = update.failure;
            if (failure != null) {
              _logGatt('bağlantı ${failure.code.name}', failure.message);
            }
            switch (update.connectionState) {
              case DeviceConnectionState.connecting:
                _link.add(BleLinkState.connecting);
              case DeviceConnectionState.connected:
                _up = true;
                _link.add(BleLinkState.connected);
                if (!connected.isCompleted) connected.complete();
              case DeviceConnectionState.disconnecting:
                break;
              case DeviceConnectionState.disconnected:
                _up = false;
                final lost = _peerRemovedPairing.hasMatch(
                  update.failure?.message ?? '',
                );
                if (lost) _link.addError(const BlePairingLostException());
                _link.add(BleLinkState.disconnected);
                if (!connected.isCompleted) {
                  connected.completeError(
                    lost
                        ? const BlePairingLostException()
                        : const BleTransportException('Bağlantı kurulamadı.'),
                  );
                }
            }
          },
          onError: (Object e) {
            _up = false;
            _logGatt('bağlantı akışı', e);
            _link.add(BleLinkState.disconnected);
            if (!connected.isCompleted) {
              connected.completeError(
                const BleTransportException('Bağlantı hatası.'),
              );
            }
          },
        );

    try {
      await (timeout == null
          ? connected.future
          : connected.future.timeout(
              timeout + const Duration(seconds: 2),
              onTimeout: () =>
                  throw const BleTransportException('Bağlantı zaman aşımı.'),
            ));
    } catch (_) {
      if (generation == _generation) await _closeConnection();
      rethrow;
    }
    // Resmî HCI kaydında bağlantı sırasında kısa bağlantı aralığı istendiği
    // görüldü. Yüksek öncelik, 247 B'lik 0x21 yazımı ve kısa el sıkışma
    // pencerelerinde GATT gecikmesini azaltır. Desteklenmezse bağlantıyı
    // düşürmeyiz; yalnız bu iyileştirme atlanır.
    try {
      await _ble.requestConnectionPriority(
        deviceId: deviceId,
        priority: ConnectionPriority.highPerformance,
      );
    } catch (_) {
      // İsteğe bağlı BLE iyileştirmesi; hata bağlantıyı geçersiz kılmaz.
    }
  }

  @override
  Future<void> discoverServices() async {
    final id = _requireDevice();
    try {
      // iOS'ta gereken servis bağlanırken bulundu; burada yalnızca okunur.
      if (!_isIos) await _ble.discoverAllServices(id);
      final services = await _ble.getDiscoveredServices(id);
      final service = services.where((s) => s.id == _serviceUuid);
      if (service.isEmpty) {
        throw const BleTransportException(
          'Smart Access servisi bulunamadı (Characteristic checks failed).',
        );
      }
      final ids = service.first.characteristics.map((c) => c.id).toSet();
      for (final c in SmartAccessChar.values) {
        if (!ids.contains(Uuid.parse(c.uuid))) {
          throw const BleTransportException(
            'Gerekli karakteristik bulunamadı (Characteristic checks failed).',
          );
        }
      }
    } on BleTransportException {
      rethrow;
    } catch (e) {
      _logGatt('servis keşfi', e);
      throw const BleTransportException('Servis keşfi başarısız.');
    }
  }

  @override
  Future<int> requestMtu(int mtu) async {
    final id = _requireDevice();
    try {
      return await _ble.requestMtu(deviceId: id, mtu: mtu);
    } catch (e) {
      _logGatt('MTU', e);
      throw const BleTransportException('MTU negotiation failed');
    }
  }

  @override
  Stream<Uint8List> subscribe(SmartAccessChar characteristic) {
    final id = _requireDevice();
    return _ble
        .subscribeToCharacteristic(_qualified(id, characteristic))
        .map((v) => Uint8List.fromList(v));
  }

  @override
  Future<void> writeRequest(
    SmartAccessChar characteristic,
    Uint8List bytes,
  ) async {
    final id = _requireDevice();
    try {
      await _ble.writeCharacteristicWithResponse(
        _qualified(id, characteristic),
        value: bytes,
      );
    } catch (e) {
      _logGatt('yazma', e);
      // Hata ayrıntısı payload içerebileceğinden açılmaz. Yeniden deneme YOK.
      throw const BleTransportException('Failed to send packet');
    }
  }

  @override
  Future<int> readRssi() async {
    final id = _requireDevice();
    try {
      return await _ble.readRssi(id);
    } catch (_) {
      // Örnekleme sık yapılır; her hata günlüğe yazılmaz.
      throw const BleTransportException('Sinyal gücü okunamadı.');
    }
  }

  @override
  Future<void> disconnect() => _closeConnection();

  // -- yardımcılar -----------------------------------------------------------

  /// Teşhis günlüğüne yalnız aşama, hata türü, GATT durum numarası ve Apple
  /// hata alanı/kodu yazılır; eklentinin hata metni cihaz adresi taşıyabileceği için yazılmaz.
  void _logGatt(String stage, Object? error) {
    final status = RegExp(
      r'status[ =:]*(\d{1,3})',
      caseSensitive: false,
    ).firstMatch('$error')?[1];
    DiagLog.instance.add(
      'GATT',
      '$stage hatası'
          '${error is String ? '' : ' (${error.runtimeType})'}'
          '${status == null ? '' : ' durum $status'}'
          '${appleErrorCodes(error)}',
    );
  }

  QualifiedCharacteristic _qualified(String id, SmartAccessChar c) =>
      QualifiedCharacteristic(
        characteristicId: Uuid.parse(c.uuid),
        serviceId: _serviceUuid,
        deviceId: id,
      );

  String _requireDevice() {
    final id = _deviceId;
    if (id == null) {
      throw const BleTransportException('Not Connected');
    }
    return id;
  }

  Future<void> _closeConnection() async {
    _generation++;
    _up = false;
    final pending = _pending;
    _pending = null;
    if (pending != null && !pending.isCompleted) {
      pending.completeError(
        const BleTransportException('Bağlantı beklemesi iptal edildi.'),
      );
    }
    final sub = _connection;
    _connection = null;
    _deviceId = null;
    if (sub != null) {
      // flutter_reactive_ble: bağlantı akışının iptali bağlantıyı keser.
      await sub.cancel();
      _link.add(BleLinkState.disconnected);
    }
  }
}
