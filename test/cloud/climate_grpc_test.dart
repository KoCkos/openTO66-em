import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http2/transport.dart';
import 'package:opento66/src/cloud/climate_grpc.dart';
import 'package:opento66/src/cloud/climate_proto.dart';
import 'package:opento66/src/core/feature_flags.dart';

/// Komut yanıtının bir durum mesajı (2. alan: durum dizgesi).
Uint8List _state(String value) =>
    grpcFrame(Uint8List.fromList([0x12, value.length, ...ascii.encode(value)]));

Future<void> _flush() => Future<void>.delayed(const Duration(milliseconds: 20));

/// Bellekte HTTP/2 sunucusu: isteğe [reply] ile yanıt verir.
ClimateGrpcClient _served(
  Future<void> Function(ServerTransportStream stream) reply, {
  Duration commandTimeout = const Duration(seconds: 5),
}) {
  return ClimateGrpcClient(
    tokenProvider: () async => 'tok',
    readFlags: () => const FeatureFlags(),
    commandTimeout: commandTimeout,
    connector: (host, port) async {
      final up = StreamController<List<int>>();
      final down = StreamController<List<int>>();
      ServerTransportConnection.viaStreams(
        up.stream,
        down.sink,
      ).incomingStreams.listen((stream) async {
        stream.incomingMessages.listen((_) {}, onError: (_) {});
        stream.sendHeaders([
          Header.ascii(':status', '200'),
          Header.ascii('content-type', 'application/grpc'),
        ]);
        await reply(stream);
      });
      return ClientTransportConnection.viaStreams(down.stream, up.sink);
    },
  );
}

Future<void> _send(ServerTransportStream stream, List<String> states) async {
  for (final s in states) {
    stream.sendData(_state(s));
  }
  await _flush();
}

void _close(ServerTransportStream stream, int status) => stream.sendHeaders([
  Header.ascii('grpc-status', '$status'),
], endStream: true);

Future<ClimateCommandOutcome> _command(ClimateGrpcClient c) =>
    c.sendCommand(vin: 'TESTVIN0000000001', activate: true, temperatureC: 22);

void main() {
  group('komut sonucu', () {
    test('COMPLETED ve FAILED okunur', () async {
      for (final (state, outcome) in [
        ('COMPLETED', ClimateCommandOutcome.completed),
        ('FAILED', ClimateCommandOutcome.failed),
      ]) {
        final c = _served((s) async {
          await _send(s, ['PENDING', state]);
          _close(s, 0);
        });
        expect(await _command(c), outcome);
      }
    });

    test('PENDING sonrası akış sıfırlanırsa yanıt yok', () async {
      final c = _served((s) async {
        await _send(s, ['PENDING']);
        s.terminate();
      });
      expect(await _command(c), ClimateCommandOutcome.noAnswer);
    });

    test('COMPLETED sonrası sıfırlanan akış başarıdır', () async {
      final c = _served((s) async {
        await _send(s, ['PENDING', 'COMPLETED']);
        s.terminate();
      });
      expect(await _command(c), ClimateCommandOutcome.completed);
    });

    test('gRPC 14 ve TIMEOUT durumu yanıt yok sayılır', () async {
      final unavailable = _served((s) async => _close(s, 14));
      expect(await _command(unavailable), ClimateCommandOutcome.noAnswer);
      final timedOut = _served((s) async {
        await _send(s, ['PENDING', 'TIMEOUT']);
        _close(s, 0);
      });
      expect(await _command(timedOut), ClimateCommandOutcome.noAnswer);
    });

    test('süre dolarsa yanıt yok', () async {
      final c = _served(
        (s) => _send(s, ['PENDING']),
        commandTimeout: const Duration(milliseconds: 200),
      );
      expect(await _command(c), ClimateCommandOutcome.noAnswer);
    });

    test('tanınmayan yanıt kabul edilir, yalnız PENDING yanıt yok', () async {
      for (final (state, outcome) in [
        ('BASKA', ClimateCommandOutcome.accepted),
        ('PENDING', ClimateCommandOutcome.noAnswer),
      ]) {
        final c = _served((s) async {
          await _send(s, [state]);
          _close(s, 0);
        });
        expect(await _command(c), outcome);
      }
    });

    test('bağlantı kurulamazsa hata atar', () async {
      final c = ClimateGrpcClient(
        tokenProvider: () async => 'tok',
        readFlags: () => const FeatureFlags(),
        connector: (host, port) async => throw const SocketException('yok'),
      );
      await expectLater(_command(c), throwsA(isA<ClimateConnectException>()));
    });
  });

  ClimateGrpcClient client({
    required bool flag,
    required void Function() onToken,
  }) {
    return ClimateGrpcClient(
      tokenProvider: () async {
        onToken();
        return 'tok';
      },
      readFlags: () => FeatureFlags(climateCommand: flag),
      connector: (host, port) async => throw StateError('ağ çağrısı olmamalı'),
    );
  }

  test(
    'climateCommand kapalıyken sendCommand StateError (token bile istenmez)',
    () async {
      var tokenCalls = 0;
      final c = client(flag: false, onToken: () => tokenCalls++);
      await expectLater(
        c.sendCommand(
          vin: 'TESTVIN0000000001',
          activate: true,
          temperatureC: 22,
        ),
        throwsStateError,
      );
      expect(tokenCalls, 0);
    },
  );

  test('16–30 °C dışı sıcaklık reddedilir', () async {
    final c = client(flag: true, onToken: () {});
    for (final t in [15.9, 30.1, double.nan, double.infinity]) {
      await expectLater(
        c.sendCommand(
          vin: 'TESTVIN0000000001',
          activate: true,
          temperatureC: t,
        ),
        throwsA(
          isA<ClimateException>().having(
            (e) => e.code,
            'code',
            'INVALID_TEMPERATURE',
          ),
        ),
        reason: 'temp=$t',
      );
    }
  });

  test('sınır değerleri (16 ve 30) bağlantı aşamasına geçer', () async {
    final c = client(flag: true, onToken: () {});
    for (final t in [16.0, 30.0]) {
      await expectLater(
        c.sendCommand(
          vin: 'TESTVIN0000000001',
          activate: false,
          temperatureC: t,
        ),
        throwsA(
          isA<ClimateException>().having(
            (e) => e.code,
            'code',
            'CLIMATE_UNAVAILABLE',
          ),
        ),
      );
    }
  });

  test('boş VIN reddedilir', () async {
    final c = client(flag: true, onToken: () {});
    await expectLater(
      c.getStatus(' '),
      throwsA(
        isA<ClimateException>().having((e) => e.code, 'code', 'INVALID_VIN'),
      ),
    );
  });
}
