import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'models.dart';

class ApiException implements Exception {
  final String message;

  /// true = Netz/Server weg -> später automatisch nochmal versuchen.
  /// false = Server hat den Rapport abgelehnt -> muss korrigiert werden.
  final bool retry;
  ApiException(this.message, {this.retry = false});
  @override
  String toString() => message;
}

class Api {
  final String server;
  final String code;
  static const _timeout = Duration(seconds: 20);

  Api(String server, this.code)
    : server = server.trim().replaceAll(RegExp(r'/+$'), '');

  Map<String, String> get _headers => {
    'Authorization': 'Bearer $code',
    'Content-Type': 'application/json; charset=utf-8',
  };

  Future<dynamic> _send(Future<http.Response> Function() req) async {
    http.Response r;
    try {
      r = await req().timeout(_timeout);
    } on TimeoutException {
      throw ApiException('Server antwortet nicht', retry: true);
    } on SocketException {
      throw ApiException('Keine Verbindung zum Server', retry: true);
    } on http.ClientException {
      throw ApiException('Keine Verbindung zum Server', retry: true);
    } on HandshakeException {
      throw ApiException('Sichere Verbindung fehlgeschlagen', retry: true);
    }
    final body = utf8.decode(r.bodyBytes);
    if (r.statusCode >= 200 && r.statusCode < 300) {
      return body.isEmpty ? null : jsonDecode(body);
    }
    String msg = 'Fehler ${r.statusCode}';
    try {
      final d = jsonDecode(body)['detail'];
      if (d is String) {
        msg = d;
      } else if (d is List && d.isNotEmpty) {
        msg = (d.first['msg'] ?? msg).toString();
      }
    } catch (_) {}
    if (r.statusCode == 401) msg = 'Zugangscode ungültig';
    final retry =
        r.statusCode >= 500 || r.statusCode == 408 || r.statusCode == 429;
    throw ApiException(msg, retry: retry);
  }

  Uri _u(String path, [Map<String, String>? q]) =>
      Uri.parse('$server$path').replace(queryParameters: q);

  Future<Worker> me() async {
    final j = await _send(() => http.get(_u('/api/me'), headers: _headers));
    return Worker.fromJson(j as Map<String, dynamic>);
  }

  Future<List<Worker>> workers() async {
    final j = await _send(
      () => http.get(_u('/api/workers'), headers: _headers),
    ) as List;
    return j.map((e) => Worker.fromJson(e as Map<String, dynamic>)).toList();
  }

  /// Gibt die Rapport-Nummer zurück.
  Future<String> submit(Rapport r) async {
    final j = await _send(
      () => http.post(
        _u('/api/reports'),
        headers: _headers,
        body: jsonEncode(r.toApiJson()),
      ),
    );
    return (j as Map<String, dynamic>)['nr'] as String;
  }

  /// Minuten des angemeldeten Mitarbeiters im Monat (YYYY-MM).
  Future<({int minuten, int tage})> stundenMonat(String month) async {
    final j = await _send(
      () => http.get(_u('/api/hours/me', {'month': month}), headers: _headers),
    ) as Map<String, dynamic>;
    return (minuten: j['minutes'] as int, tage: j['tage'] as int);
  }
}
