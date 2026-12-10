import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'models.dart';

/// Lokaler Speicher: Zugang, Mitarbeiterliste, alle Rapporte (Entwürfe + Warteschlange).
class Store {
  Store._();
  static final Store i = Store._();

  late SharedPreferences _p;
  String server = '';
  String code = '';
  Worker? me;
  List<Worker> workers = [];
  List<Rapport> rapporte = [];
  bool _sending = false;

  bool get angemeldet => server.isNotEmpty && code.isNotEmpty && me != null;
  Api get api => Api(server, code);

  Future<void> load() async {
    _p = await SharedPreferences.getInstance();
    server = _p.getString('server') ?? '';
    code = _p.getString('code') ?? '';
    final meJson = _p.getString('me');
    me = meJson == null ? null : Worker.fromJson(jsonDecode(meJson));
    workers = (jsonDecode(_p.getString('workers') ?? '[]') as List)
        .map((e) => Worker.fromJson(e as Map<String, dynamic>))
        .toList();
    rapporte = [];
    for (final e in jsonDecode(_p.getString('rapporte') ?? '[]') as List) {
      try {
        rapporte.add(Rapport.fromJson(e as Map<String, dynamic>));
      } catch (_) {
        /* kaputten Eintrag überspringen */
      }
    }
    _aufraeumen();
  }

  Future<void> anmelden(String server, String code) async {
    final api = Api(server, code);
    final m = await api.me();
    final w = await api.workers();
    this.server = api.server;
    this.code = code.trim();
    me = m;
    workers = w;
    await _p.setString('server', this.server);
    await _p.setString('code', this.code);
    await _p.setString('me', jsonEncode(m.toJson()));
    await _p.setString(
      'workers',
      jsonEncode(w.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> abmelden() async {
    server = '';
    code = '';
    me = null;
    await _p.remove('server');
    await _p.remove('code');
    await _p.remove('me');
  }

  Future<void> workersAktualisieren() async {
    workers = await api.workers();
    await _p.setString(
      'workers',
      jsonEncode(workers.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> speichern(Rapport r) async {
    r.geaendert = DateTime.now();
    final idx = rapporte.indexWhere((x) => x.id == r.id);
    if (idx >= 0) {
      rapporte[idx] = r;
    } else {
      rapporte.add(r);
    }
    await _persist();
  }

  Future<void> loeschen(Rapport r) async {
    rapporte.removeWhere((x) => x.id == r.id);
    await _persist();
  }

  Future<void> _persist() => _p.setString(
    'rapporte',
    jsonEncode(rapporte.map((r) => r.toJson()).toList()),
  );

  /// Gesendete Rapporte nach 60 Tagen lokal entfernen (sind ja im Büro).
  void _aufraeumen() {
    final grenze = DateTime.now().subtract(const Duration(days: 60));
    rapporte.removeWhere(
      (r) => r.status == RapportStatus.gesendet && r.geaendert.isBefore(grenze),
    );
  }

  List<Rapport> get wartend =>
      rapporte.where((r) => r.status == RapportStatus.wartend).toList();

  /// Alle bestätigten, noch nicht gesendeten Rapporte senden.
  /// Gibt die Anzahl erfolgreich gesendeter zurück.
  Future<int> warteschlangeSenden() async {
    if (_sending || !angemeldet) return 0;
    _sending = true;
    var ok = 0;
    try {
      for (final r in wartend) {
        try {
          r.nr = await api.submit(r);
          r.status = RapportStatus.gesendet;
          r.fehler = null;
          ok++;
        } on ApiException catch (e) {
          r.fehler = e.message;
          if (!e.retry) {
            // Server lehnt ab -> zurück zum Entwurf, damit man es korrigieren kann
            r.status = RapportStatus.entwurf;
          } else {
            await speichern(r);
            break; // Netz weg: Rest gar nicht erst versuchen
          }
        }
        await speichern(r);
      }
    } finally {
      _sending = false;
    }
    return ok;
  }
}
