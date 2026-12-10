import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'models.dart';
import 'store.dart';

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
    } on http.ClientException {
      throw ApiException('Keine Verbindung zum Server', retry: true);
    } catch (_) {
      // Socket-/TLS-Fehler (Handy) bzw. Netzwerkfehler (Browser)
      throw ApiException('Keine Verbindung zum Server', retry: true);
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

  /// Demo-Modus: kein Server, alles lokal (zum Ausprobieren der App).
  bool get demo => server == Store.demoServer;

  static const demoWorkers = [
    Worker(1, 'Robin', admin: true),
    Worker(2, 'Hans Muster'),
    Worker(3, 'Peter Kälin'),
  ];

  Uri _u(String path, [Map<String, String>? q]) =>
      Uri.parse('$server$path').replace(queryParameters: q);

  Future<Worker> me() async {
    if (demo) return demoWorkers.first;
    final j = await _send(() => http.get(_u('/api/me'), headers: _headers));
    return Worker.fromJson(j as Map<String, dynamic>);
  }

  Future<List<Worker>> workers() async {
    if (demo) return demoWorkers;
    final j = await _send(
      () => http.get(_u('/api/workers'), headers: _headers),
    ) as List;
    return j.map((e) => Worker.fromJson(e as Map<String, dynamic>)).toList();
  }

  /// Gibt die Rapport-Nummer zurück.
  Future<String> submit(Rapport r) async {
    if (demo) {
      await Future<void>.delayed(const Duration(milliseconds: 700));
      final n =
          [
            ...Store.i.demoAndere,
            ...Store.i.rapporte,
          ].where((x) => x.nr != null).length +
          1;
      Store.i.demoErledigen(r);
      return '${r.datum.year}-${n.toString().padLeft(4, '0')}';
    }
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
    if (demo) {
      // aus den lokal "gesendeten" Rapporten des Demo-Benutzers rechnen
      var minuten = 0;
      final tage = <String>{};
      for (final r in Store.i.rapporte) {
        if (r.status != RapportStatus.gesendet) continue;
        if (!isoDatum(r.datum).startsWith(month)) continue;
        for (final e in r.eintraege) {
          if (e.workerId == demoWorkers.first.id) {
            minuten += e.minutes ?? 0;
            tage.add(isoDatum(r.datum));
          }
        }
      }
      return (minuten: minuten, tage: tage.length);
    }
    final j = await _send(
      () => http.get(_u('/api/hours/me', {'month': month}), headers: _headers),
    ) as Map<String, dynamic>;
    return (minuten: j['minutes'] as int, tage: j['tage'] as int);
  }

  // ------------------------------------------------------------ Baustellen

  Future<List<Baustelle>> baustellen() async {
    if (demo) return Store.i.baustellen;
    final j = await _send(
      () => http.get(_u('/api/baustellen'), headers: _headers),
    ) as List;
    return j.map((e) => Baustelle.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<Baustelle> baustelleAnlegen(
    String kunde,
    String adresse,
    String objekt,
  ) async {
    if (demo) {
      final b = Baustelle(
        Store.i.baustellen.fold(0, (m, b) => b.id > m ? b.id : m) + 1,
        kunde.trim(),
        adresse.trim(),
        objekt.trim(),
      );
      return b;
    }
    final j = await _send(
      () => http.post(
        _u('/api/baustellen'),
        headers: _headers,
        body: jsonEncode({
          'kunde': kunde,
          'adresse': adresse,
          'objekt': objekt,
        }),
      ),
    );
    return Baustelle.fromJson(j as Map<String, dynamic>);
  }

  /// Was andere heute auf dieser Baustelle schon an Material erfasst haben.
  Future<List<GeteiltesMaterial>> baustelleMaterial(
    int baustelleId,
    DateTime datum,
    String ohneRapport,
  ) async {
    if (demo) {
      final summe =
          <
            String,
            ({String artikel, String einheit, double menge, List<String> von})
          >{};
      for (final r in [...Store.i.demoAndere, ...Store.i.rapporte]) {
        if (r.status != RapportStatus.gesendet || r.id == ohneRapport) continue;
        if (r.baustelleId != baustelleId ||
            isoDatum(r.datum) != isoDatum(datum)) {
          continue;
        }
        final wer = r.eintraege.isEmpty ? '?' : r.eintraege.first.workerName;
        for (final m in r.material) {
          final a = summe[m.schluessel];
          summe[m.schluessel] = (
            artikel: a?.artikel ?? m.artikel,
            einheit: a?.einheit ?? m.einheit,
            menge: (a?.menge ?? 0) + m.menge,
            von: [...?a?.von, if (!(a?.von.contains(wer) ?? false)) wer],
          );
        }
      }
      return [
        for (final a in summe.values)
          GeteiltesMaterial(a.artikel, a.einheit, a.menge, a.von),
      ];
    }
    final j = await _send(
      () => http.get(
        _u('/api/baustellen/$baustelleId/material', {
          'datum': isoDatum(datum),
          'ohne_rapport': ohneRapport,
        }),
        headers: _headers,
      ),
    ) as List;
    return j
        .map((e) => GeteiltesMaterial.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  // ------------------------------------------------------------ Offerte

  Future<({bool hatPdf, List<Position> positionen})> positionen(
    int baustelleId,
  ) async {
    if (demo) {
      return (
        hatPdf: false,
        positionen: Store.i.demoPositionen[baustelleId] ?? <Position>[],
      );
    }
    final j = await _send(
      () => http.get(
        _u('/api/baustellen/$baustelleId/positionen'),
        headers: _headers,
      ),
    ) as Map<String, dynamic>;
    return (
      hatPdf: (j['hat_pdf'] ?? false) as bool,
      positionen: (j['positionen'] as List)
          .map((e) => Position.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }

  /// PDF hochladen. Gibt die herausgelesenen Positionen als Vorschlag zurück.
  Future<List<Position>> offerteHochladen(
    int baustelleId,
    Uint8List pdf,
  ) async {
    if (demo) {
      throw ApiException('Im Demo kann keine Offerte hochgeladen werden.');
    }
    final j = await _send(
      () => http.post(
        _u('/api/baustellen/$baustelleId/offerte'),
        headers: {..._headers, 'Content-Type': 'application/pdf'},
        body: pdf,
      ),
    ) as Map<String, dynamic>;
    return (j['vorschlag'] as List)
        .map((e) => Position.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<List<Position>> positionenSpeichern(
    int baustelleId,
    List<Position> liste,
  ) async {
    if (demo) {
      Store.i.demoPositionenSetzen(baustelleId, liste);
      return Store.i.demoPositionen[baustelleId]!;
    }
    final j = await _send(
      () => http.put(
        _u('/api/baustellen/$baustelleId/positionen'),
        headers: _headers,
        body: jsonEncode(liste.map((p) => p.toApiJson()).toList()),
      ),
    ) as Map<String, dynamic>;
    return (j['positionen'] as List)
        .map((e) => Position.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Kurzlebiger Link zum Offerte-PDF (öffnet im Browser/PDF-Viewer).
  Future<Uri> offerteLink(int baustelleId) async {
    final j = await _send(
      () => http.get(
        _u('/api/baustellen/$baustelleId/offerte-link'),
        headers: _headers,
      ),
    ) as Map<String, dynamic>;
    return Uri.parse('$server${j['pfad']}');
  }
}
