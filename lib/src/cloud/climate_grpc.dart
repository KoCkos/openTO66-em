/// İklim gRPC istemcisi (HTTP/2, package:http2).
///
/// `ApiHosts.climateHost:climatePort` — `climateStatus` (server-streaming; ilk
/// mesaj yeterli) ve `climateCommand`. Belge: docs/BULUT.md.
///
/// GÜVENLİK:
///  - Komut yazma yolu `FeatureFlags.climateCommand` AÇIK değilse [StateError]
///    atar; sıcaklık 16–30 °C dışında reddedilir.
///  - Bu istemci komutu kendiliğinden yinelemez: [ClimateGrpcClient.sendCommand]
///    bir kez gönderir ve sonucu bildirir. Yanıtsız kalan klima komutunun sınırlı
///    yinelenmesine `ui/climate_control.dart` karar verir.
///  - Token/VIN hata mesajlarına ve loglara yazılmaz.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http2/transport.dart';

import '../diag/diag_log.dart';
import '../core/app_config.dart';
import '../core/feature_flags.dart';
import 'api_client.dart';
import 'climate_proto.dart';
import 'models.dart';

/// Hata kodları: CLIMATE_TIMEOUT, CLIMATE_UNAVAILABLE, CLIMATE_INVALID_RESPONSE,
/// CLIMATE_REJECTED, INVALID_TEMPERATURE, INVALID_VIN, `CLIMATE_GRPC_n`.
class ClimateException implements Exception {
  const ClimateException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'ClimateException($code): $message';
}

/// İstek daha gönderilmeden bağlantı kurulamadı: araca hiçbir şey gitmedi.
class ClimateConnectException extends ClimateException {
  const ClimateConnectException()
    : super('CLIMATE_UNAVAILABLE', 'İklim servisine bağlanılamadı.');
}

/// Gönderilmiş bir klima komutunun sonucu.
enum ClimateCommandOutcome {
  /// Araç komutu uyguladı.
  completed,

  /// Araç komutu uygulamadı.
  failed,

  /// Akış düzgün bitti ama tanınan bir sonuç okunmadı; başarı sayılır.
  accepted,

  /// İstek gitti, sonuç gelmedi: araç yanıt vermemiş olabilir.
  noAnswer,
}

/// HTTP/2 bağlantısı açan fonksiyon (testte sahte bağlantı enjekte edilebilir).
typedef ClimateConnector = Future<ClientTransportConnection> Function(
  String host,
  int port,
);

Future<ClientTransportConnection> _defaultConnector(
  String host,
  int port,
) async {
  final socket = await SecureSocket.connect(
    host,
    port,
    supportedProtocols: const ['h2'],
  );
  if (socket.selectedProtocol != 'h2') {
    socket.destroy();
    throw const ClimateException(
      'CLIMATE_UNAVAILABLE',
      'İklim servisi HTTP/2 sunmuyor.',
    );
  }
  return ClientTransportConnection.viaSocket(socket);
}

class _Session {
  ClientTransportConnection? connection;
  ClientTransportStream? stream;

  Future<void> close() async {
    try {
      stream?.terminate();
    } catch (_) {}
    try {
      await connection?.terminate();
    } catch (_) {}
  }
}

/// Yanıt akışından o ana kadar okunanlar. Akış koparsa da elde kalır.
class _Reply {
  int? httpStatus;
  int? grpcStatus;
  String? grpcMessage;
  final messages = <Uint8List>[];

  /// Komut akışında son okunan durum dizgesi.
  String? state;

  String get detail =>
      grpcMessage == null || grpcMessage!.isEmpty ? '' : ': $grpcMessage';
}

class ClimateGrpcClient {
  ClimateGrpcClient({
    required this._tokenProvider,
    required this._readFlags,
    this.timeout = const Duration(seconds: 8),
    this.connectTimeout = const Duration(seconds: 15),
    this.commandTimeout = const Duration(seconds: 75),
    ClimateConnector? connector,
  }) : _connector = connector ?? _defaultConnector;

  final AccessTokenProvider _tokenProvider;
  final FeatureFlags Function() _readFlags;
  final ClimateConnector _connector;
  String get _host => ApiHosts.climateHost;
  int get _port => ApiHosts.climatePort;

  /// Durum okumasının üst süresi (bağlantı dâhil).
  final Duration timeout;

  /// Komutta bağlantı kurmanın üst süresi.
  final Duration connectTimeout;

  /// Komut gittikten sonra yanıt akışının üst süresi. Normalde akış sonuç
  /// gelince kapanır; süre yalnızca üst sınırdır.
  final Duration commandTimeout;

  /// `climateStatus` — ilk durum mesajı yeterli (salt okunur).
  Future<ClimateStatus> getStatus(String vin) async {
    _requireVin(vin);
    final watch = Stopwatch()..start();
    try {
      final status = await _readStatus(vin);
      final t = status.temperatureC;
      final what = !status.available
          ? 'bilgi yok'
          : '${status.activate == true ? 'açık' : 'kapalı'}'
                '${t == null ? '' : ', hedef ${t.round()}°'}';
      _log('durum okundu: $what (${watch.elapsedMilliseconds} ms)');
      return status;
    } catch (e) {
      final why = switch (e) {
        ClimateException() => e.code,
        ApiException() => 'HTTP ${e.statusCode ?? '-'}',
        _ => '${e.runtimeType}',
      };
      _log('durum okunamadı: $why (${watch.elapsedMilliseconds} ms)');
      rethrow;
    }
  }

  Future<ClimateStatus> _readStatus(String vin) async {
    final token = await _token();
    final session = _Session();
    final reply = _Reply();
    Future<void> exchange() async {
      session.connection = await _connector(_host, _port);
      _openStream(
        session,
        token,
        ApiPaths.grpcGetClimate,
        encodeGetClimateControlRequest(vin),
      );
      // Server-streaming: ilk durum mesajı yeterli.
      await _read(session.stream!, reply, () => reply.messages.isEmpty);
    }

    try {
      await exchange().timeout(timeout);
      _checkRefused(reply);
      _checkHttp(reply);
      final grpc = reply.grpcStatus;
      if (grpc != null && grpc != 0 && reply.messages.isEmpty) {
        throw _grpcError(reply);
      }
      if (reply.messages.isEmpty) {
        throw const ClimateException(
          'CLIMATE_UNAVAILABLE',
          'İklim servisinden yanıt alınamadı.',
        );
      }
      return decodeClimateStatus(reply.messages.first);
    } on TimeoutException {
      throw const ClimateException(
        'CLIMATE_TIMEOUT',
        'İklim servisi zaman aşımına uğradı.',
      );
    } on ClimateException {
      rethrow;
    } on ApiException {
      rethrow;
    } on ClimateProtoException {
      throw const ClimateException(
        'CLIMATE_INVALID_RESPONSE',
        'İklim yanıtı çözümlenemedi.',
      );
    } catch (_) {
      // SocketException / TLS / http2 taşıma hataları; ayrıntı sızdırılmaz.
      throw const ClimateException(
        'CLIMATE_UNAVAILABLE',
        'İklim servisine bağlanılamadı.',
      );
    } finally {
      await session.close();
    }
  }

  /// `climateCommand` — YAZMA. Bayrak kapalıysa [StateError].
  ///
  /// İstek gitmeden bağlantı kurulamazsa [ClimateConnectException], oturum ya da
  /// izin reddinde hata atar. Gittikten sonra sonucu döndürür.
  Future<ClimateCommandOutcome> sendCommand({
    required String vin,
    required bool activate,
    required double temperatureC,
  }) async {
    if (!_readFlags().climateCommand) {
      throw StateError(
        'İklim komutu kapalı: "climateCommand" özellik bayrağı açık olmalı '
        've komut ayrıca kullanıcı tarafından onaylanmalıdır.',
      );
    }
    _requireVin(vin);
    if (!temperatureC.isFinite ||
        temperatureC < RouteShareConfig.minTempC ||
        temperatureC > RouteShareConfig.maxTempC) {
      throw const ClimateException(
        'INVALID_TEMPERATURE',
        'Sıcaklık 16–30 °C arasında olmalıdır.',
      );
    }
    final label = activate ? 'aç ${temperatureC.round()}°' : 'kapat';
    _log('komut gönderiliyor: $label');
    final payload = encodeClimateControlCommandRequest(
      vin: vin,
      activate: activate,
      temperatureC: temperatureC,
    );
    final token = await _token();
    final watch = Stopwatch()..start();
    final session = _Session();
    try {
      try {
        session.connection = await _connect();
        _log('bağlandı (${watch.elapsedMilliseconds} ms)');
        _openStream(session, token, ApiPaths.grpcSendClimate, payload);
      } catch (e) {
        _log(
          'bağlanılamadı (${e.runtimeType}, ${watch.elapsedMilliseconds} ms)',
        );
        throw const ClimateConnectException();
      }

      // Komut yanıtı bir AKIŞtır: ilk mesaj "bekliyor", gerçek sonuç
      // (COMPLETED/FAILED) sonra gelir. Akışı sonuna kadar okuruz; erken kesmek
      // komutu araç tarafında iptal edebilir.
      final reply = _Reply();
      Object? broken;
      try {
        await _read(
          session.stream!,
          reply,
          () => true,
          since: watch,
        ).timeout(commandTimeout);
      } catch (e) {
        broken = e;
        final code = RegExp(r'errorCode: (\d+)').firstMatch('$e')?.group(1);
        _log(
          'akış koptu: ${e.runtimeType}'
          '${code == null ? '' : ', http2 kod $code'} (${_seconds(watch)})',
        );
      }
      final outcome = _outcome(reply, broken);
      final name = switch (outcome) {
        ClimateCommandOutcome.completed => 'COMPLETED',
        ClimateCommandOutcome.failed => 'FAILED',
        ClimateCommandOutcome.accepted => 'bilinmiyor',
        ClimateCommandOutcome.noAnswer => 'yanıt yok',
      };
      _log('komut sonucu: $name (${_seconds(watch)})');
      return outcome;
    } finally {
      await session.close();
    }
  }

  ClimateCommandOutcome _outcome(_Reply reply, Object? broken) {
    // Akış sonradan kopsa da okunan sonuç geçerlidir.
    if (reply.state == 'COMPLETED') return ClimateCommandOutcome.completed;
    if (reply.state == 'FAILED') return ClimateCommandOutcome.failed;

    final http = reply.httpStatus;
    final grpc = reply.grpcStatus;
    if ((http != null && http != 200) || (grpc != null && grpc != 0)) {
      _log('yanıt: HTTP ${http ?? '-'}, gRPC ${grpc ?? '-'}${reply.detail}');
    }
    _checkRefused(reply);
    // Ağ geçidinin "araçtan yanıt yok" durumları (gRPC UNAVAILABLE karşılığı).
    if (http == 502 || http == 503 || http == 504) {
      return ClimateCommandOutcome.noAnswer;
    }
    _checkHttp(reply);
    // Okunan son durum COMPLETED/FAILED değilse (PENDING, TIMEOUT …) araç
    // komutu yanıtlamadı; akış düzgün kapanmış olsa bile.
    if (reply.state != null) return ClimateCommandOutcome.noAnswer;
    if (broken is ClimateProtoException) {
      throw const ClimateException(
        'CLIMATE_INVALID_RESPONSE',
        'İklim yanıtı çözümlenemedi.',
      );
    }
    // UNKNOWN(2), DEADLINE_EXCEEDED(4), UNAVAILABLE(14); kopan ya da sonuç
    // başlığı gelmeden kapanan akış.
    if (broken != null ||
        grpc == null ||
        grpc == 2 ||
        grpc == 4 ||
        grpc == 14) {
      return ClimateCommandOutcome.noAnswer;
    }
    if (grpc != 0 && reply.messages.isEmpty) throw _grpcError(reply);
    // Şema doğrulanmadığı için tanınmayan yanıt başarı sayılır
    // (bkz. climateCommandState).
    return ClimateCommandOutcome.accepted;
  }

  void _requireVin(String vin) {
    if (vin.trim().isEmpty) {
      throw const ClimateException('INVALID_VIN', 'Araç bilgisi eksik.');
    }
  }

  Future<String> _token() async {
    final token = await _tokenProvider();
    if (token == null || token.isEmpty) {
      throw const ApiAuthException('Oturum bulunamadı. Giriş yapın.');
    }
    return token;
  }

  Future<ClientTransportConnection> _connect() {
    final pending = _connector(_host, _port);
    return pending.timeout(
      connectTimeout,
      onTimeout: () {
        // Geç açılan bağlantı açık kalmasın.
        pending.then((c) => c.terminate()).ignore();
        throw TimeoutException('bağlantı', connectTimeout);
      },
    );
  }

  void _openStream(
    _Session session,
    String token,
    String path,
    Uint8List payload,
  ) {
    final stream = session.connection!.makeRequest([
      Header.ascii(':method', 'POST'),
      Header.ascii(':scheme', 'https'),
      Header.ascii(':path', path),
      Header.ascii(':authority', '$_host:$_port'),
      Header.ascii('content-type', 'application/grpc'),
      Header.ascii('te', 'trailers'),
      Header.ascii('authorization', 'Bearer $token'),
      Header.ascii('grpc-accept-encoding', 'identity'),
      Header.ascii('user-agent', 'opento66/0.1 (own-vehicle)'),
    ]);
    session.stream = stream;
    stream.sendData(grpcFrame(payload), endStream: true);
  }

  /// Akışı [reply] içine okur; [more] `false` dönünce bırakır. [since]
  /// verilirse her durum değişikliği geçen süreyle yazılır.
  Future<void> _read(
    ClientTransportStream stream,
    _Reply reply,
    bool Function() more, {
    Stopwatch? since,
  }) async {
    final decoder = GrpcFrameDecoder();
    await for (final m in stream.incomingMessages) {
      if (m is HeadersStreamMessage) {
        for (final h in m.headers) {
          final name = ascii.decode(h.name, allowInvalid: true);
          if (name == ':status') {
            reply.httpStatus = int.tryParse(
              utf8.decode(h.value, allowMalformed: true),
            );
          } else if (name == 'grpc-status') {
            reply.grpcStatus = int.tryParse(
              utf8.decode(h.value, allowMalformed: true),
            );
          } else if (name == 'grpc-message') {
            reply.grpcMessage = _decodeGrpcMessage(h.value);
          }
        }
      } else if (m is DataStreamMessage) {
        for (final message in decoder.add(m.bytes)) {
          reply.messages.add(message);
          if (since == null) continue;
          final state = climateCommandState([message]);
          if (state == null || state == reply.state) continue;
          reply.state = state;
          _log('durum: $state (+${_seconds(since)})');
        }
        if (!more()) break;
      }
    }
  }

  /// 401 / UNAUTHENTICATED(16): oturum geçersiz. 403 / PERMISSION_DENIED(7):
  /// oturum geçerli ama bu işlem için izin yok.
  void _checkRefused(_Reply reply) {
    final codes =
        '(HTTP ${reply.httpStatus ?? '-'}, '
        'gRPC ${reply.grpcStatus ?? '-'}${reply.detail})';
    if (reply.httpStatus == 401 || reply.grpcStatus == 16) {
      throw ApiAuthException(
        'Araç servisi oturumu reddetti $codes. Yeniden giriş yapın.',
      );
    }
    if (reply.httpStatus == 403 || reply.grpcStatus == 7) {
      throw ClimateException(
        'CLIMATE_PERMISSION_DENIED',
        'Araç servisi bu işleme izin vermedi $codes.',
      );
    }
  }

  void _checkHttp(_Reply reply) {
    final status = reply.httpStatus;
    if (status != null && status != 200) {
      throw ClimateException(
        'CLIMATE_UNAVAILABLE',
        'İklim servisi beklenmeyen bir HTTP durumu döndürdü ($status).',
      );
    }
  }

  ClimateException _grpcError(_Reply reply) => ClimateException(
    'CLIMATE_GRPC_${reply.grpcStatus}',
    'İklim servisi hata döndürdü (gRPC ${reply.grpcStatus}${reply.detail}).',
  );

  static void _log(String line) => DiagLog.instance.add('KLİMA', line);

  static String _seconds(Stopwatch watch) =>
      '${(watch.elapsedMilliseconds / 1000).toStringAsFixed(1).replaceAll('.', ',')} sn';
}

/// `grpc-message` başlığını çözer (yüzde kodlu UTF-8). VIN'e benzeyen
/// diziler ve uzun token benzeri parçalar maskelenir; en fazla 160 karakter.
String _decodeGrpcMessage(List<int> raw) {
  var text = utf8.decode(raw, allowMalformed: true);
  try {
    text = Uri.decodeComponent(text);
  } catch (_) {}
  text = text
      .replaceAll(RegExp(r'\b[A-HJ-NPR-Z0-9]{17}\b'), '<VIN>')
      .replaceAll(RegExp(r'eyJ[A-Za-z0-9._-]+'), '<TOKEN>');
  return text.length > 160 ? '${text.substring(0, 160)}…' : text;
}
