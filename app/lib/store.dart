import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'models.dart';

/// Standard-Server – die Arbeiter müssen nur ihren Code eingeben.
/// Im Browser (iPhone-Web-App) ist es die Adresse, von der die App geladen wurde.
final String kStandardServer = kIsWeb
    ? Uri.base.resolve('..').toString().replaceAll(RegExp(r'/+$'), '')
    : 'https://cipher-messenger.ch:8443/rapport';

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

  /// Nur Demo: Rapporte der anderen (erscheinen nicht in der eigenen Liste,
  /// liefern aber das "schon erfasste" Material).
  List<Rapport> demoAndere = [];

  /// Nur Demo: Offert-Positionen pro Baustelle.
  Map<int, List<Position>> demoPositionen = {};

  void demoPositionenSetzen(int baustelleId, List<Position> liste) {
    final alt = {
      for (final p in demoPositionen[baustelleId] ?? <Position>[])
        '${p.nr}|${p.text}': p,
    };
    var id = 1000;
    demoPositionen[baustelleId] = [
      for (final p in liste)
        Position(
          id: alt['${p.nr}|${p.text}']?.id ?? id++,
          nr: p.nr,
          text: p.text,
          menge: p.menge,
          einheit: p.einheit,
          erledigtAm: alt['${p.nr}|${p.text}']?.erledigtAm,
          erledigtVon: alt['${p.nr}|${p.text}']?.erledigtVon,
        ),
    ];
  }

  /// Nur Demo: Positionen eines gesendeten Rapports als erledigt markieren.
  void demoErledigen(Rapport r) {
    final liste = demoPositionen[r.baustelleId];
    if (liste == null) return;
    demoPositionen[r.baustelleId!] = [
      for (final p in liste)
        r.erledigt.contains(p.id) && !p.erledigt
            ? Position(
                id: p.id,
                nr: p.nr,
                text: p.text,
                menge: p.menge,
                einheit: p.einheit,
                erledigtAm: isoDatum(r.datum),
                erledigtVon: me?.name,
              )
            : p,
    ];
  }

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
    demoAndere = [
      for (final e in jsonDecode(_p.getString('demo_andere') ?? '[]') as List)
        Rapport.fromJson(e as Map<String, dynamic>),
    ];
    baustellen = (jsonDecode(_p.getString('baustellen') ?? '[]') as List)
        .map((e) => Baustelle.fromJson(e as Map<String, dynamic>))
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

  /// Demo ohne Server: Beispiel-Mitarbeiter, -Baustellen und -Rapporte anlegen.
  Future<void> demoStarten() async {
    await anmelden(demoServer, 'demo');
    final w = Api.demoWorkers;
    final heute = DateTime.now();
    DateTime tag(int vor) => DateTime(heute.year, heute.month, heute.day - vor);
    ZeitEintrag zeit(Worker x, String start, String ende, int pause) =>
        ZeitEintrag(
          workerId: x.id,
          workerName: x.name,
          start: start,
          ende: ende,
          pauseMin: pause,
        );

    const kaelin = Baustelle(
      1,
      'Familie Kälin',
      'Hauptstrasse 12, 8840 Einsiedeln',
      'EFH, Wohnzimmer + Gang',
    );
    const kloster = Baustelle(
      2,
      'Kloster Einsiedeln',
      'Kloster 1, 8840 Einsiedeln',
      'Gästehaus, Gang 2. OG',
    );
    const gemeinde = Baustelle(
      3,
      'Gemeinde Einsiedeln',
      'Brüel, 8840 Einsiedeln',
      'Schulhaus Brüel',
    );
    baustellen = [kaelin, kloster, gemeinde];
    demoPositionen = {
      kaelin.id: [
        Position(
          id: 1,
          nr: '1.1',
          text: 'Boden und Möbel abdecken, Fenster abkleben',
          menge: 1,
          einheit: 'Pausch',
          erledigtAm: isoDatum(tag(0)),
          erledigtVon: 'Hans Muster',
        ),
        Position(
          id: 2,
          nr: '1.2',
          text: 'Risse ausfräsen und spachteln, Spachtelstellen schleifen',
          menge: 12,
          einheit: 'm',
        ),
        Position(
          id: 3,
          nr: '2.1',
          text: 'Wände Wohnzimmer, Dispersion weiss matt, 2 Anstriche',
          menge: 86.5,
          einheit: 'm2',
        ),
        Position(
          id: 4,
          nr: '2.2',
          text: 'Decke Wohnzimmer, Dispersion 2×',
          menge: 32,
          einheit: 'm2',
        ),
        Position(
          id: 5,
          nr: '3.1',
          text: 'Wände Gang, Dispersion weiss matt, 2 Anstriche',
          menge: 41,
          einheit: 'm2',
        ),
        Position(
          id: 6,
          nr: '4.1',
          text: 'Türrahmen schleifen und lackieren',
          menge: 4,
          einheit: 'Stk',
        ),
      ],
    };
    await _baustellenSpeichern();

    Rapport auf(
      Baustelle b, {
      required DateTime datum,
      required String arbeiten,
      required List<ZeitEintrag> eintraege,
      List<MaterialPos>? material,
      RapportStatus status = RapportStatus.entwurf,
      String? nr,
    }) => Rapport(
      datum: datum,
      baustelleId: b.id,
      kunde: b.kunde,
      adresse: b.adresse,
      objekt: b.objekt,
      arbeiten: arbeiten,
      eintraege: eintraege,
      material: material,
      status: status,
      nr: nr,
    );

    demoAndere = [
      // Hans war heute schon auf derselben Baustelle und hat die Farbe erfasst
      auf(
        kaelin,
        datum: tag(0),
        arbeiten: 'Decke im Wohnzimmer 2× gestrichen.',
        eintraege: [zeit(w[1], '07:00', '12:00', 15)],
        material: [
          MaterialPos(
            artikel: 'Dispersion weiss matt',
            menge: 15,
            einheit: 'l',
          ),
          MaterialPos(artikel: 'Abdeckvlies', menge: 1.5, einheit: 'Rolle'),
        ],
        status: RapportStatus.gesendet,
        nr: '${heute.year}-0003',
      ),
    ];
    await _p.setString(
      'demo_andere',
      jsonEncode(demoAndere.map((r) => r.toJson()).toList()),
    );

    rapporte = [
      // eigener Entwurf: Material noch leer – die App zeigt, was Hans schon erfasst hat
      auf(
        kaelin,
        datum: tag(0),
        arbeiten: 'Wände im Gang gespachtelt und gestrichen.',
        eintraege: [zeit(w[0], '07:00', '16:30', 60)],
      ),
      auf(
        kloster,
        datum: tag(2),
        arbeiten: 'Türrahmen geschliffen und lackiert.',
        eintraege: [zeit(w[0], '07:00', '12:00', 15)],
        material: [
          MaterialPos(
            artikel: 'Acryllack weiss seidenmatt',
            menge: 0.75,
            einheit: 'l',
          ),
        ],
        status: RapportStatus.gesendet,
        nr: '${heute.year}-0002',
      ),
      auf(
        gemeinde,
        datum: tag(5),
        arbeiten: 'Schulzimmer 3 gestrichen.',
        eintraege: [
          zeit(w[0], '07:00', '16:45', 60),
          zeit(w[2], '07:00', '16:45', 60),
        ],
        status: RapportStatus.gesendet,
        nr: '${heute.year}-0001',
      ),
    ];
    await _persist();
  }

  // ------------------------------------------------------------ Baustellen

  List<Baustelle> baustellen = [];

  Future<void> _baustellenSpeichern() => _p.setString(
    'baustellen',
    jsonEncode(baustellen.map((b) => b.toJson()).toList()),
  );

  Future<void> baustellenAktualisieren() async {
    if (demo) return;
    baustellen = await api.baustellen();
    await _baustellenSpeichern();
  }

  /// Neue/gewählte Baustelle zuoberst in der lokalen Liste merken.
  Future<void> baustelleMerken(Baustelle b) async {
    baustellen = [b, ...baustellen.where((x) => x.id != b.id)];
    await _baustellenSpeichern();
  }

  Future<void> abmelden() async {
    if (demo) {
      rapporte = [];
      baustellen = [];
      demoAndere = [];
      demoPositionen = {};
      await _p.remove('demo_andere');
      await _persist();
      await _baustellenSpeichern();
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
