/// Bibliothèque officielle Wariguai pour Flutter & Dart (Dart 3.0+).
/// Documentation : https://developpeur.wariguai.com/docs#flutter
///
/// IMPORTANT SÉCURITÉ MOBILE :
/// - Dans une application Flutter (Android / iOS), ne mettez JAMAIS votre clé secrète `sk_live_…`
///   dans l'application. Utilisez [WariguaiMobile] qui appelle votre propre serveur backend, puis
///   ouvre la page de paiement `checkout_url` dans un navigateur intégré (Custom Tabs / SFSafariViewController).
/// - Côté serveur Dart (Dart Frog, Shelf, Serverpod…), utilisez [WariguaiServer] avec votre clé secrète
///   pour créer les encaissements (Payin), lancer les versements/retraits (Payout), envoyer des SMS
///   et vérifier les webhooks signés.

library wariguai;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

const String wariguaiVersion = '1.3.0';
const String wariguaiDefaultBaseUrl = 'https://api.wariguai.com/api/v1';

/// Erreur renvoyée par Wariguai (`status` = code HTTP, `code` = ex. invalid_amount).
class WariguaiException implements Exception {
  final String message;
  final int status;
  final String code;
  final dynamic raw;

  WariguaiException(
    this.message, {
    this.status = 0,
    this.code = 'network_error',
    this.raw,
  });

  @override
  String toString() => 'WariguaiException($status $code): $message';
}

/// Résultat d'une initiation de paiement retournée par votre backend à l'application Flutter.
class WariguaiCheckoutSession {
  final String paymentId;
  final String checkoutUrl;
  final String status;

  WariguaiCheckoutSession({
    required this.paymentId,
    required this.checkoutUrl,
    required this.status,
  });

  factory WariguaiCheckoutSession.fromJson(Map<String, dynamic> json) {
    return WariguaiCheckoutSession(
      paymentId: (json['payment_id'] ?? json['id'] ?? '').toString(),
      checkoutUrl: (json['checkout_url'] ?? '').toString(),
      status: (json['status'] ?? 'pending').toString(),
    );
  }
}

/// Client léger pour application **Flutter mobile** (sans aucune clé secrète dans l'APK/IPA).
///
/// Parcours recommandé :
/// 1. `startPayment(...)` appelle votre backend (qui lui crée le paiement Wariguai avec `sk_live_…`)
///    et récupère `checkoutUrl` + `paymentId`.
/// 2. Vous ouvrez `session.checkoutUrl` avec `url_launcher` (`LaunchMode.inAppBrowserView`) ou `webview_flutter`.
/// 3. Au retour dans l'application, appelez `checkStatus(session.paymentId)` sur votre backend.
class WariguaiMobile {
  final String backendUrl;
  final Map<String, String> defaultHeaders;
  final Duration timeout;

  WariguaiMobile({
    required String backendUrl,
    this.defaultHeaders = const {},
    this.timeout = const Duration(seconds: 20),
  }) : backendUrl = backendUrl.replaceAll(RegExp(r'/+$'), '');

  /// Demande à votre backend de créer un paiement Wariguai (Payin).
  Future<WariguaiCheckoutSession> startPayment({
    required int amount,
    required String reference,
    String? description,
    String? returnUrl,
    String endpoint = '/paiements/wariguai',
    Map<String, dynamic>? extra,
  }) async {
    final payload = <String, dynamic>{
      'amount': amount,
      'reference': reference,
      if (description != null) 'description': description,
      if (returnUrl != null) 'return_url': returnUrl,
      ...?extra,
    };
    final data = await _postJson('$backendUrl$endpoint', payload);
    return WariguaiCheckoutSession.fromJson(data);
  }

  /// Vérifie auprès de votre backend si le paiement est confirmé (`status == 'succeeded'`).
  Future<Map<String, dynamic>> checkStatus(
    String paymentId, {
    String endpointPrefix = '/paiements/wariguai',
  }) async {
    final encoded = Uri.encodeComponent(paymentId);
    return _getJson('$backendUrl$endpointPrefix/$encoded');
  }

  Future<bool> isPaid(
    String paymentId, {
    String endpointPrefix = '/paiements/wariguai',
  }) async {
    final data = await checkStatus(paymentId, endpointPrefix: endpointPrefix);
    return data['paid'] == true || data['status'] == 'succeeded';
  }

  Future<Map<String, dynamic>> _postJson(String url, Map<String, dynamic> body) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final req = await client.postUrl(Uri.parse(url)).timeout(timeout);
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      defaultHeaders.forEach((k, v) => req.headers.set(k, v));
      req.add(utf8.encode(jsonEncode(body)));
      final res = await req.close().timeout(timeout);
      final text = await res.transform(utf8.decoder).join();
      final decoded = text.isEmpty ? <String, dynamic>{} : jsonDecode(text);
      if (res.statusCode >= 200 && res.statusCode < 300 && decoded is Map<String, dynamic>) {
        return decoded;
      }
      final msg = decoded is Map ? (decoded['error']?.toString() ?? 'Erreur ${res.statusCode}') : 'Erreur ${res.statusCode}';
      throw WariguaiException(msg, status: res.statusCode, code: 'backend_error', raw: decoded);
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> _getJson(String url) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final req = await client.getUrl(Uri.parse(url)).timeout(timeout);
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      defaultHeaders.forEach((k, v) => req.headers.set(k, v));
      final res = await req.close().timeout(timeout);
      final text = await res.transform(utf8.decoder).join();
      final decoded = text.isEmpty ? <String, dynamic>{} : jsonDecode(text);
      if (res.statusCode >= 200 && res.statusCode < 300 && decoded is Map<String, dynamic>) {
        return decoded;
      }
      throw WariguaiException('Erreur ${res.statusCode}', status: res.statusCode, code: 'backend_error', raw: decoded);
    } finally {
      client.close(force: true);
    }
  }
}

/// Client complet Wariguai pour **Dart côté serveur** (Dart Frog, Shelf, Serverpod…).
/// Gère Payin (encaissements), Payout (retraits/versements), Liens, API SMS, Solde et Webhooks.
class WariguaiServer {
  final String secretKey;
  final String baseUrl;
  final Duration timeout;
  final String mode;

  WariguaiServer(
    this.secretKey, {
    String? baseUrl,
    this.timeout = const Duration(seconds: 20),
  })  : baseUrl = (baseUrl ?? wariguaiDefaultBaseUrl).replaceAll(RegExp(r'/+$'), ''),
        mode = secretKey.startsWith('sk_live_') ? 'live' : 'test' {
    if (!RegExp(r'^sk_(test|live)_[0-9A-Za-z]{32}$').hasMatch(secretKey)) {
      throw ArgumentError('Clé secrète Wariguai invalide : utilise sk_test_… ou sk_live_… (côté serveur uniquement).');
    }
  }

  // ───── Payin (Paiements entrants) ─────

  Future<Map<String, dynamic>> createPayment(Map<String, dynamic> params, {String? idempotencyKey}) =>
      request('POST', '/payments', body: params, idempotencyKey: idempotencyKey);

  Future<Map<String, dynamic>> getPayment(String paymentId) =>
      request('GET', '/payments/${Uri.encodeComponent(paymentId)}');

  Future<Map<String, dynamic>> listPayments([Map<String, dynamic>? query]) =>
      request('GET', '/payments${_qs(query)}');

  Future<Map<String, dynamic>> cancelPayment(String paymentId) =>
      request('POST', '/payments/${Uri.encodeComponent(paymentId)}/cancel');

  Future<Map<String, dynamic>> simulatePayment(String paymentId, {String outcome = 'succeeded'}) =>
      request('POST', '/payments/${Uri.encodeComponent(paymentId)}/simulate', body: {'outcome': outcome});

  Future<bool> isPaid(String paymentId) async => (await getPayment(paymentId))['status'] == 'succeeded';

  // ───── Payout (Retraits / Versements sortants) ─────

  Future<Map<String, dynamic>> createPayout(Map<String, dynamic> params, {String? idempotencyKey}) =>
      request('POST', '/payouts', body: params, idempotencyKey: idempotencyKey);

  Future<Map<String, dynamic>> getPayout(String payoutId) =>
      request('GET', '/payouts/${Uri.encodeComponent(payoutId)}');

  Future<Map<String, dynamic>> listPayouts([Map<String, dynamic>? query]) =>
      request('GET', '/payouts${_qs(query)}');

  // ───── Liens de paiement ─────

  Future<Map<String, dynamic>> createLink(Map<String, dynamic> params) =>
      request('POST', '/links', body: params);

  Future<Map<String, dynamic>> getLink(String linkId) =>
      request('GET', '/links/${Uri.encodeComponent(linkId)}');

  Future<Map<String, dynamic>> listLinks([Map<String, dynamic>? query]) =>
      request('GET', '/links${_qs(query)}');

  Future<Map<String, dynamic>> disableLink(String linkId) =>
      request('POST', '/links/${Uri.encodeComponent(linkId)}/disable');

  Future<Map<String, dynamic>> enableLink(String linkId) =>
      request('POST', '/links/${Uri.encodeComponent(linkId)}/enable');

  // ───── API SMS (format international +indicatif obligatoire) ─────

  Future<Map<String, dynamic>> sendSms(Map<String, dynamic> params, {String? idempotencyKey}) =>
      request('POST', '/sms', body: params, idempotencyKey: idempotencyKey);

  Future<Map<String, dynamic>> getSms(String smsId) =>
      request('GET', '/sms/${Uri.encodeComponent(smsId)}');

  Future<Map<String, dynamic>> listSms([Map<String, dynamic>? query]) =>
      request('GET', '/sms${_qs(query)}');

  Future<Map<String, dynamic>> getSmsBalance() => request('GET', '/sms/balance');

  // ───── Solde & Moyens de paiement ─────

  Future<Map<String, dynamic>> getBalance() => request('GET', '/balance');
  Future<Map<String, dynamic>> getChannels() => request('GET', '/channels');

  // ───── Requête HTTP ─────

  Future<Map<String, dynamic>> request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    String? idempotencyKey,
  }) async {
    final key = method == 'POST' ? (idempotencyKey ?? _randomKey()) : null;
    WariguaiException? lastError;

    for (var attempt = 1; attempt <= 2; attempt++) {
      final client = HttpClient()..connectionTimeout = timeout;
      try {
        final uri = Uri.parse('$baseUrl$path');
        final req = await client.openUrl(method, uri).timeout(timeout);
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $secretKey');
        req.headers.set(HttpHeaders.acceptHeader, 'application/json');
        req.headers.set(HttpHeaders.userAgentHeader, 'wariguai-dart/$wariguaiVersion');
        if (method == 'POST') {
          req.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
          if (key != null) req.headers.set('Idempotency-Key', key);
          req.add(utf8.encode(jsonEncode(body ?? const <String, dynamic>{})));
        }
        final res = await req.close().timeout(timeout);
        final text = await res.transform(utf8.decoder).join();
        final dynamic decoded = text.isEmpty ? <String, dynamic>{} : jsonDecode(text);
        if (res.statusCode >= 200 && res.statusCode < 300) {
          return decoded is Map<String, dynamic> ? decoded : <String, dynamic>{};
        }
        final err = decoded is Map && decoded['error'] is Map ? decoded['error'] as Map : const {};
        lastError = WariguaiException(
          (err['message'] ?? 'Erreur Wariguai ${res.statusCode}').toString(),
          status: res.statusCode,
          code: (err['code'] ?? 'api_error').toString(),
          raw: decoded,
        );
        if (res.statusCode < 500 || attempt == 2) throw lastError;
      } on WariguaiException {
        rethrow;
      } catch (e) {
        lastError = WariguaiException('Wariguai injoignable : $e');
        if (attempt == 2) throw lastError;
      } finally {
        client.close(force: true);
      }
      await Future<void>.delayed(const Duration(milliseconds: 800));
    }
    throw lastError!;
  }

  static String _qs(Map<String, dynamic>? query) {
    if (query == null || query.isEmpty) return '';
    final filtered = <String, String>{};
    query.forEach((k, v) {
      if (v != null && v.toString().isNotEmpty) filtered[k] = v.toString();
    });
    if (filtered.isEmpty) return '';
    return '?${Uri(queryParameters: filtered).query}';
  }

  static String _randomKey() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }
}
