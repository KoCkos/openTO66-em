/// SADECE TEST İÇİN: sahte BLE taşıması. Gerçek BLE'ye HİÇ dokunmaz.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:opento66/src/core/app_config.dart';
import 'package:opento66/src/ble/ble_errors.dart';
import 'package:opento66/src/ble/ble_transport.dart';
import 'package:opento66/src/ble/hlc.dart';

/// Taşımaya yazılan tek GATT değeri.
class FakeWrite {
  FakeWrite(this.char, this.bytes);

  final SmartAccessChar char;
  final Uint8List bytes;
}

class FakeBleTransport implements BleTransport {
  FakeBleTransport({this.mtu = BleGatt.attMtu});

  /// `requestMtu` dönüş değeri.
  int mtu;

  final List<FakeWrite> writes = <FakeWrite>[];
  int scanCalls = 0;
  int connectCalls = 0;
  int disconnectCalls = 0;
  bool failConnect = false;

  /// İlk N `connect` çağrısı geçici taşıma hatasıyla reddedilir (retry testi).
  int failConnectTimes = 0;

  /// Her yazmadan SONRA (mikro görev olarak) çağrılır; araç davranışı simülasyonu.
  void Function(FakeWrite write)? onWrite;

  final StreamController<Uint8List> _cmd =
      StreamController<Uint8List>.broadcast();
  final StreamController<Uint8List> _status =
      StreamController<Uint8List>.broadcast();
  final StreamController<BleLinkState> _link =
      StreamController<BleLinkState>.broadcast();

  /// Taramanın verdiği sonuçlar; [scanOpen] ise akış bunlardan sonra kapanmaz.
  List<BleScanResult> scanResults = const [
    BleScanResult(deviceId: 'fake-device', name: 'Example Car TEST', rssi: -40),
  ];
  bool scanOpen = false;

  @override
  Stream<BleScanResult> scan({
    String? devicePrefix,
    BleScanStats? stats,
  }) async* {
    scanCalls++;
    for (final r in scanResults) {
      stats?.seen.add(r.deviceId);
      yield r;
    }
    if (scanOpen) await Completer<void>().future;
  }

  @override
  Future<void> connect(
    String deviceId, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    connectCalls++;
    if (failConnect || failConnectTimes > 0) {
      if (failConnectTimes > 0) failConnectTimes--;
      throw const BleTransportException('sahte bağlantı hatası');
    }
    _link.add(BleLinkState.connected);
  }

  /// [waitFor] bu tamamlanana kadar bekler; [disconnect] hatayla bitirir.
  Completer<void>? waitGate;
  int waitCalls = 0;
  final waitedFor = <String>[];

  @override
  Future<void> waitFor(String deviceId) async {
    waitCalls++;
    waitedFor.add(deviceId);
    final gate = waitGate ??= Completer<void>();
    await gate.future;
  }

  @override
  Stream<BleLinkState> get linkState => _link.stream;

  @override
  Future<void> discoverServices() async {}

  @override
  Future<int> requestMtu(int requested) async => mtu;

  @override
  Stream<Uint8List> subscribe(SmartAccessChar characteristic) =>
      characteristic == SmartAccessChar.command ? _cmd.stream : _status.stream;

  @override
  Future<void> writeRequest(
    SmartAccessChar characteristic,
    Uint8List bytes,
  ) async {
    final w = FakeWrite(characteristic, Uint8List.fromList(bytes));
    writes.add(w);
    final hook = onWrite;
    if (hook != null) {
      scheduleMicrotask(() => hook(w));
    }
  }

  /// Sıradaki sinyal gücü okumalarının döndüreceği değer.
  int rssi = -50;
  int rssiReads = 0;

  @override
  Future<int> readRssi() async {
    rssiReads++;
    return rssi;
  }

  @override
  Future<void> disconnect() async {
    disconnectCalls++;
    final waiting = waitGate;
    waitGate = null;
    if (waiting != null && !waiting.isCompleted) {
      waiting.completeError(const BleTransportException('sahte iptal'));
    }
    _link.add(BleLinkState.disconnected);
  }

  // -- araç (car) tarafı simülasyonu -------------------------------------------

  /// Ham GATT bildirimi gönderir.
  void emitRaw(SmartAccessChar c, Uint8List value) {
    (c == SmartAccessChar.command ? _cmd : _status).add(
      Uint8List.fromList(value),
    );
  }

  /// Bildirim aboneliği hatası (reddedilen eşleşme burada görünür).
  void emitNotifyError(SmartAccessChar c, Object error) {
    (c == SmartAccessChar.command ? _cmd : _status).addError(error);
  }

  /// TEK BLOKLUK HLc mesajı bildirir (car→app mesajları ≤ 85 B). Çok blok için
  /// gelen alan sırası asimetrisi nedeniyle `toIncomingOrder` kullanın.
  void emitHlc(SmartAccessChar c, int command, Uint8List payload) {
    final blocks = HlcCodec.encode(command, payload);
    assert(blocks.length == 1);
    emitRaw(c, blocks.single);
  }

  /// Bağlantı kopması simülasyonu.
  void simulateLinkLoss() => _link.add(BleLinkState.disconnected);

  /// Araç eşleşme kaydını silmiş: iOS nedeni bildirip bağlantıyı keser.
  void simulatePairingLost() {
    _link.addError(const BlePairingLostException());
    simulateLinkLoss();
  }

  Future<void> close() async {
    await _cmd.close();
    await _status.close();
    await _link.close();
  }
}
