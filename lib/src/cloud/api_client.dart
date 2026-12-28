/// Kimlik doğrulamalı REST istemcisi (GET/POST).
///
/// Auth modülüne DOĞRUDAN bağımlılık yoktur: token, constructor'a enjekte edilen
/// [AccessTokenProvider] ile alınır (UI dalgası `AuthController.validAccessToken`
/// bağlar). Token/VIN hata mesajlarına ve loglara yazılmaz.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../diag/diag_log.dart';
import '../core/api_profile.dart';
import '../core/mask.dart';

/// Geçerli (gerekirse yenilenmiş) erişim token'ını döndürür; oturum yoksa null.
typedef AccessTokenProvider = Future<String?> Function();

/// Tüm bulut istemci hatalarının tabanı. Mesaj Türkçe ve hassas veri içermez.
class ApiException implements Exception {
  const ApiException(this.message, {this.statusCode, this.serverMessage});

  final String message;
  final int? statusCode;

  /// Sunucunun hata gövdesinden çıkarılan, TEMİZLENMİŞ (VIN/token/kimlik/uzun
  /// veri maskeli, ≤160 karakter) kısa mesaj. Yalnızca teşhis içindir;
  /// [toString]'e KONMAZ.
  final String? serverMessage;

  @override
  String toString() => 'ApiException($statusCode): $message';
}

/// 401/403 veya token yok → UI yeniden kimlik doğrulamaya yönlendirmeli.
class ApiAuthException extends ApiException {
  const ApiAuthException([
    super.message = 'Oturum geçersiz veya süresi dolmuş. Yeniden giriş yapın.',
    int? statusCode,
    String? serverMessage,
  ]) : super(statusCode: statusCode, serverMessage: serverMessage);
}

/// Zaman aşımı / bağlantı hatası.
class ApiNetworkException extends ApiException {
  const ApiNetworkException(super.message);
}

/// 2xx/beklenen dışı HTTP durumu.
class ApiHttpException extends ApiException {
  const ApiHttpException(
    super.message, {
    super.statusCode,
    super.serverMessage,
  });
}

/// Yanıt JSON olarak çözümlenemedi.
class ApiFormatException extends ApiException {
  const ApiFormatException([
    super.message = 'Sunucudan beklenmeyen bir yanıt geldi.',
  ]);
}

class ApiClient {
  ApiClient({
    required this._tokenProvider,
    http.Client? httpClient,
    this.timeout = const Duration(seconds: 20),
    this.userAgent = 'opento66/0.1 (own-vehicle)',
  }) : _http = httpClient ?? http.Client();

  final AccessTokenProvider _tokenProvider;
  final http.Client _http;
  final Duration timeout;

  final String userAgent;

  /// GET → çözümlenmiş JSON. 204/boş gövde → null. [emptyStatuses] içindeki
  /// durumlar (örn. 404) hata değil "kayıt yok" sayılır → null.
  Future<Object?> getJson(
    String base,
    String path, {
    Map<String, String>? query,
    Set<int> emptyStatuses = const {},
  }) {
    return _send('GET', base, path, query: query, emptyStatuses: emptyStatuses);
  }

  /// POST (JSON gövde) → çözümlenmiş JSON; 204/boş gövde → null.
  Future<Object?> postJson(
    String base,
    String path, {
    required Object body,
    Map<String, String>? query,
  }) {
    return _send('POST', base, path, query: query, body: body);
  }

  Uri _uri(String base, String path, Map<String, String>? query) {
    final b = Uri.parse(base);
    return b.replace(
      path: path,
      queryParameters: (query == null || query.isEmpty) ? null : query,
    );
  }

  Future<Object?> _send(
    String method,
    String base,
    String path, {
    Map<String, String>? query,
    Object? body,
    Set<int> emptyStatuses = const {},
  }) async {
    final token = await _tokenProvider();
    if (token == null || token.isEmpty) {
      throw const ApiAuthException('Oturum bulunamadı. Giriş yapın.');
    }
    final headers = <String, String>{
      'Authorization': 'Bearer $token',
      'Accept': 'application/json',
      'Accept-Language': 'tr',
      ...?ApiProfile.active?.headers,
      'User-Agent': userAgent,
      if (body != null) 'Content-Type': 'application/json',
    };
    final uri = _uri(base, path, query);

    // Günlüğe adres ve yol değil, API dosyasındaki alan adları yazılır.
    final call = '$method ${describeApiCall(ApiProfile.active, base, path)}';
    final watch = Stopwatch()..start();
    http.Response response;
    try {
      final future = method == 'POST'
          ? _http.post(uri, headers: headers, body: jsonEncode(body))
          : _http.get(uri, headers: headers);
      response = await future.timeout(timeout);
    } on TimeoutException {
      DiagLog.instance.add(
        'API',
        '$call zaman aşımı (${watch.elapsedMilliseconds} ms)',
      );
      throw const ApiNetworkException('Servis zaman aşımına uğradı.');
    } on Exception catch (e) {
      // SocketException / TLS vb.; hata metni (URL/VIN içerebilir) taşınmaz.
      DiagLog.instance.add(
        'API',
        '$call ulaşılamadı: ${describeNetworkError(e)} '
            '(${watch.elapsedMilliseconds} ms) · adres ya da bağlantı sorunu',
      );
      throw const ApiNetworkException('Servise ulaşılamadı.');
    }

    final status = response.statusCode;
    final bytes = response.bodyBytes.length;
    final size = bytes < 1024
        ? '$bytes B'
        : '${(bytes / 1024).toStringAsFixed(1).replaceAll('.', ',')} KB';
    final line =
        '$call → HTTP $status (${watch.elapsedMilliseconds} ms, $size)';
    final empty = emptyStatuses.contains(status) || status == 204;
    final ok = status >= 200 && status < 300;

    Object? decoded;
    var badJson = false;
    if (ok && !empty) {
      final text = utf8.decode(response.bodyBytes, allowMalformed: true).trim();
      if (text.isNotEmpty) {
        try {
          decoded = jsonDecode(text);
        } on FormatException {
          badJson = true;
        }
      }
    }

    final serverMessage = ok || status == 204
        ? null
        : _serverMessage(response, token);
    final type = _contentType(response);
    final html = type != null && !type.contains('json');
    DiagLog.instance.add(
      'API',
      <String>[
        line,
        if (empty && status != 204 && !ok) 'kayıt yok sayıldı',
        if (badJson) 'JSON çözümlenemedi',
        if ((!ok || badJson) && status != 204 && html) 'içerik: $type',
        if (status == 404) 'API dosyasındaki bu yol yanlış olabilir',
        if (status == 401 || status == 403)
          'oturum ya da API dosyasındaki giriş ayarları/başlıklar yanlış '
              'olabilir',
        if (badJson) 'API dosyasındaki adres yanlış olabilir',
        // HTML sayfasının metni yazılmaz.
        if (serverMessage != null && !_looksLikeHtml(response))
          'sunucu: ${_forLog(serverMessage, query, body)}',
      ].join(' · '),
    );

    if (status == 401 || status == 403) {
      throw ApiAuthException(
        'Araç servisi bu oturumu reddetti. Yeniden giriş yapın.',
        status,
        serverMessage,
      );
    }
    if (empty) return null;
    if (!ok) {
      throw ApiHttpException(
        'Servis hatası (HTTP $status).',
        statusCode: status,
        serverMessage: serverMessage,
      );
    }
    if (badJson) throw const ApiFormatException();
    return decoded;
  }

  static bool _looksLikeHtml(http.Response response) =>
      _contentType(response) == 'text/html' ||
      utf8
          .decode(response.bodyBytes, allowMalformed: true)
          .trimLeft()
          .startsWith('<');

  static String? _contentType(http.Response response) {
    final value = response.headers['content-type']?.split(';').first.trim();
    if (value == null) return null;
    final lower = value.toLowerCase();
    return RegExp(r'^[a-z]+/[a-z0-9+-]+$').hasMatch(lower) ? lower : null;
  }

  /// Sunucu mesajı isteğin ve API dosyasının değerlerini yineleyebilir.
  String _forLog(String message, Map<String, String>? query, Object? body) {
    Iterable<String> leaves(Object? v) sync* {
      if (v is Map) {
        for (final e in v.values) {
          yield* leaves(e);
        }
      } else if (v is Iterable) {
        for (final e in v) {
          yield* leaves(e);
        }
      } else if (v != null && v is! bool) {
        yield '$v';
      }
    }

    return scrubServerMessage(
      message,
      secrets: [
        ...?ApiProfile.active?.secretValues,
        ...leaves(query),
        ...leaves(body),
      ],
    );
  }

  static const _messageKeys = <String>[
    'message',
    'Message',
    'detail',
    'error_description',
    'errorMessage',
    'error',
    'title',
    'description',
  ];

  /// Hata gövdesinden kısa, TEMİZLENMİŞ bir mesaj çıkarır (yoksa null).
  /// JSON ise bilinen mesaj alanları (+ varsa `code`/`errorCode`) kullanılır,
  /// değilse ham metin (HTML etiketleri atılarak). Token/VIN/uzun veri maskelenir.
  String? _serverMessage(http.Response response, String token) {
    final text = utf8.decode(response.bodyBytes, allowMalformed: true).trim();
    if (text.isEmpty) return null;
    String picked;
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map) {
        String? msg;
        for (final k in _messageKeys) {
          final v = decoded[k];
          if (v is String && v.trim().isNotEmpty) {
            msg = v;
            break;
          }
        }
        final code = decoded['errorCode'] ?? decoded['code'];
        final body = msg ?? jsonEncode(decoded);
        picked = (code is String || code is num) ? '[$code] $body' : body;
      } else if (decoded is String) {
        picked = decoded;
      } else {
        picked = text;
      }
    } on FormatException {
      picked = text;
    }
    if (picked.startsWith('<')) {
      picked = picked.replaceAll(RegExp(r'<[^>]*>'), ' ');
    }
    final clean = sanitizeServerText(picked, secrets: <String>[token]);
    return clean.isEmpty ? null : clean;
  }

  /// Alttaki HTTP istemcisini kapatır.
  void close() => _http.close();
}
