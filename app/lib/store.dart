import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'models.dart';

/// Standard-Server – die Arbeiter müssen nur ihren Code eingeben.
const kStandardServer = 'https://cipher-messenger.ch:8443/rapport';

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

  static const demoServer = 'demo';
  bool get demo => server == demoServer;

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

  /// Demo ohne Server: Beispiel-Mitarbeiter und -Rapporte anlegen.
  Future<void> demoStarten() async {
    await anmelden(demoServer, 'demo');
    final w = Api.demoWorkers;
    final heute = DateTime.now();
    DateTime tag(int vor) => DateTime(heute.year, heute.month, heute.day - vor);
    rapporte = [
      Rapport(
        datum: tag(0),
        kunde: 'Familie Kälin',
        adresse: 'Hauptstrasse 12, 8840 Einsiedeln',
        objekt: 'EFH, Wohnzimmer + Gang',
        arbeiten:
            'Wände abgedeckt, Risse gespachtelt und geschliffen. '
            '2× gestrichen mit Dispersion weiss matt.',
        eintraege: [
          ZeitEintrag(
            workerId: w[0].id,
            workerName: w[0].name,
            start: '07:00',
            ende: '17:15',
            pauseMin: 75,
          ),
          ZeitEintrag(
            workerId: w[1].id,
            workerName: w[1].name,
            start: '07:30',
            ende: '16:00',
            pauseMin: 60,
          ),
        ],
        material: [
          MaterialPos(
            artikel: 'Dispersion weiss matt',
            menge: 15,
            einheit: 'l',
          ),
          MaterialPos(artikel: 'Abdeckvlies', menge: 1.5, einheit: 'Rolle'),
        ],
      ),
      Rapport(
        datum: tag(2),
        kunde: 'Kloster Einsiedeln',
        objekt: 'Gästehaus, Gang 2. OG',
        arbeiten: 'Türrahmen geschliffen und lackiert.',
        eintraege: [
          ZeitEintrag(
            workerId: w[0].id,
            workerName: w[0].name,
            start: '07:00',
            ende: '12:00',
            pauseMin: 15,
          ),
        ],
        status: RapportStatus.gesendet,
        nr: '${heute.year}-0002',
      ),
      Rapport(
        datum: tag(5),
        kunde: 'Gemeinde Einsiedeln',
        objekt: 'Schulhaus Brüel',
        arbeiten: 'Schulzimmer 3 gestrichen.',
        eintraege: [
          ZeitEintrag(
            workerId: w[0].id,
            workerName: w[0].name,
            start: '07:00',
            ende: '16:45',
            pauseMin: 60,
          ),
          ZeitEintrag(
            workerId: w[2].id,
            workerName: w[2].name,
            start: '07:00',
            ende: '16:45',
            pauseMin: 60,
          ),
        ],
        status: RapportStatus.gesendet,
        nr: '${heute.year}-0001',
      ),
    ];
    await _persist();
  }

  Future<void> abmelden() async {
    if (demo) {
      rapporte = [];
      await _persist();
    }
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
