import 'package:uuid/uuid.dart';

enum RapportStatus { entwurf, wartend, gesendet }

/// "07:30" -> 450, ungültig -> null
int? parseHhmm(String s) {
  final p = s.split(':');
  if (p.length != 2) return null;
  final h = int.tryParse(p[0]);
  final m = int.tryParse(p[1]);
  if (h == null || m == null || h < 0 || h > 23 || m < 0 || m > 59) return null;
  return h * 60 + m;
}

String fmtHhmm(int minutes) =>
    '${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';

String fmtStunden(int minutes) => (minutes / 60).toStringAsFixed(2);

String fmtDatum(DateTime d) {
  const tage = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];
  return '${tage[d.weekday - 1]}, ${d.day.toString().padLeft(2, '0')}.'
      '${d.month.toString().padLeft(2, '0')}.${d.year}';
}

String isoDatum(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

class Worker {
  final int id;
  final String name;

  /// Chef/Büro: darf Offerten hochladen und Positionen bearbeiten.
  final bool admin;
  const Worker(this.id, this.name, {this.admin = false});

  factory Worker.fromJson(Map<String, dynamic> j) => Worker(
    j['id'] as int,
    j['name'] as String,
    admin: (j['is_admin'] ?? false) as bool,
  );
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'is_admin': admin};
}

/// Regiearbeit: nicht in der Offerte, wird nach Aufwand abgerechnet.
class RegieEintrag {
  String beschreibung;
  int workerId;
  String workerName;
  int minuten;

  RegieEintrag({
    this.beschreibung = '',
    required this.workerId,
    required this.workerName,
    this.minuten = 0,
  });

  factory RegieEintrag.fromJson(Map<String, dynamic> j) => RegieEintrag(
    beschreibung: j['beschreibung'] as String,
    workerId: j['worker_id'] as int,
    workerName: (j['worker_name'] ?? '') as String,
    minuten: j['minuten'] as int,
  );

  Map<String, dynamic> toJson() => {
    'beschreibung': beschreibung,
    'worker_id': workerId,
    'worker_name': workerName,
    'minuten': minuten,
  };

  Map<String, dynamic> toApiJson() => {
    'beschreibung': beschreibung.trim(),
    'worker_id': workerId,
    'minuten': minuten,
  };
}

/// Position aus der Offerte einer Baustelle.
class Position {
  final int id; // 0 = noch nicht gespeichert (Vorschlag)
  String nr;
  String text;
  double? menge;
  String einheit;
  final String? erledigtAm;
  final String? erledigtVon;

  Position({
    this.id = 0,
    this.nr = '',
    this.text = '',
    this.menge,
    this.einheit = '',
    this.erledigtAm,
    this.erledigtVon,
  });

  bool get erledigt => erledigtAm != null;

  String get mengeText =>
      menge == null ? einheit : '${fmtMenge(menge!)} $einheit'.trim();

  factory Position.fromJson(Map<String, dynamic> j) => Position(
    id: (j['id'] ?? 0) as int,
    nr: (j['nr'] ?? '') as String,
    text: (j['text'] ?? '') as String,
    menge: (j['menge'] as num?)?.toDouble(),
    einheit: (j['einheit'] ?? '') as String,
    erledigtAm: j['erledigt_am'] as String?,
    erledigtVon: j['erledigt_von'] as String?,
  );

  Map<String, dynamic> toApiJson() => {
    'nr': nr.trim(),
    'text': text.trim(),
    'menge': menge,
    'einheit': einheit.trim(),
  };
}

class ZeitEintrag {
  int workerId;
  String workerName;
  String start;
  String ende;
  int pauseMin;

  ZeitEintrag({
    required this.workerId,
    required this.workerName,
    this.start = '07:00',
    this.ende = '17:00',
    this.pauseMin = 60,
  });

  /// Arbeitsminuten, oder null wenn Zeiten nicht aufgehen.
  int? get minutes {
    final s = parseHhmm(start), e = parseHhmm(ende);
    if (s == null || e == null || e <= s) return null;
    final m = e - s - pauseMin;
    return m > 0 ? m : null;
  }

  factory ZeitEintrag.fromJson(Map<String, dynamic> j) => ZeitEintrag(
    workerId: j['worker_id'] as int,
    workerName: (j['worker_name'] ?? '') as String,
    start: j['start'] as String,
    ende: j['ende'] as String,
    pauseMin: j['pause_min'] as int,
  );

  Map<String, dynamic> toJson() => {
    'worker_id': workerId,
    'worker_name': workerName,
    'start': start,
    'ende': ende,
    'pause_min': pauseMin,
  };

  Map<String, dynamic> toApiJson() => {
    'worker_id': workerId,
    'start': start,
    'ende': ende,
    'pause_min': pauseMin,
  };
}

String normText(String s) =>
    s.toLowerCase().split(RegExp(r'\s+')).where((t) => t.isNotEmpty).join(' ');

String fmtMenge(double d) => d == d.roundToDouble()
    ? d.toInt().toString()
    : d
          .toStringAsFixed(2)
          .replaceAll(RegExp(r'0+$'), '')
          .replaceAll(RegExp(r'\.$'), '');

class MaterialPos {
  String artikel;
  double menge;
  String einheit;

  /// true = Material, das ein anderer auf dieser Baustelle schon erfasst hat.
  /// [menge] ist dann nur die zusätzliche Menge (oft 0).
  bool mitbenutzt;

  /// true = Material für eine Regiearbeit (separat abgerechnet).
  bool regie;

  MaterialPos({
    this.artikel = '',
    this.menge = 0,
    this.einheit = '',
    this.mitbenutzt = false,
    this.regie = false,
  });

  String get schluessel => '${normText(artikel)}|${normText(einheit)}';

  factory MaterialPos.fromJson(Map<String, dynamic> j) => MaterialPos(
    artikel: j['artikel'] as String,
    menge: (j['menge'] as num).toDouble(),
    einheit: (j['einheit'] ?? '') as String,
    mitbenutzt: (j['mitbenutzt'] ?? false) as bool,
    regie: (j['regie'] ?? false) as bool,
  );

  Map<String, dynamic> toJson() => {
    'artikel': artikel,
    'menge': menge,
    'einheit': einheit,
    'mitbenutzt': mitbenutzt,
    'regie': regie,
  };
}

class Baustelle {
  final int id;
  final String kunde;
  final String adresse;
  final String objekt;
  const Baustelle(this.id, this.kunde, this.adresse, this.objekt);

  String get titel => objekt.isEmpty ? kunde : '$kunde · $objekt';

  factory Baustelle.fromJson(Map<String, dynamic> j) => Baustelle(
    j['id'] as int,
    j['kunde'] as String,
    (j['adresse'] ?? '') as String,
    (j['objekt'] ?? '') as String,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'kunde': kunde,
    'adresse': adresse,
    'objekt': objekt,
  };
}

/// Material, das andere heute auf derselben Baustelle schon erfasst haben.
class GeteiltesMaterial {
  final String artikel;
  final String einheit;
  final double menge;
  final List<String> von;
  const GeteiltesMaterial(this.artikel, this.einheit, this.menge, this.von);

  String get schluessel => '${normText(artikel)}|${normText(einheit)}';

  factory GeteiltesMaterial.fromJson(Map<String, dynamic> j) =>
      GeteiltesMaterial(
        j['artikel'] as String,
        (j['einheit'] ?? '') as String,
        (j['menge'] as num).toDouble(),
        (j['von'] as List).cast<String>(),
      );
}

class Rapport {
  final String id;
  DateTime datum;
  int? baustelleId;
  String kunde;
  String adresse;
  String objekt;
  String arbeiten;
  String bemerkungen;
  List<ZeitEintrag> eintraege;
  List<MaterialPos> material;
  List<RegieEintrag> regie;

  /// IDs der Offert-Positionen, die mit diesem Rapport fertig werden.
  List<int> erledigt;
  RapportStatus status;
  String? nr; // vom Server vergeben
  String? fehler; // letzte Fehlermeldung vom Server
  DateTime geaendert;

  Rapport({
    String? id,
    DateTime? datum,
    this.baustelleId,
    this.kunde = '',
    this.adresse = '',
    this.objekt = '',
    this.arbeiten = '',
    this.bemerkungen = '',
    List<ZeitEintrag>? eintraege,
    List<MaterialPos>? material,
    List<RegieEintrag>? regie,
    List<int>? erledigt,
    this.status = RapportStatus.entwurf,
    this.nr,
    this.fehler,
    DateTime? geaendert,
  }) : id = id ?? const Uuid().v4(),
       datum = datum ?? DateTime.now(),
       eintraege = eintraege ?? [],
       material = material ?? [],
       regie = regie ?? [],
       erledigt = erledigt ?? [],
       geaendert = geaendert ?? DateTime.now();

  int get totalMinutes => eintraege.fold(0, (sum, e) => sum + (e.minutes ?? 0));

  int get regieMinutes => regie.fold(0, (sum, e) => sum + e.minuten);

  bool get bearbeitbar => status == RapportStatus.entwurf;

  /// Liste der Probleme, leer = darf gesendet werden.
  List<String> pruefen() {
    final p = <String>[];
    if (kunde.trim().isEmpty) p.add('Baustelle fehlt');
    if (eintraege.isEmpty) p.add('Mindestens ein Mitarbeiter mit Arbeitszeit');
    final ids = <int>{};
    for (final e in eintraege) {
      if (e.minutes == null) {
        p.add('Arbeitszeit von ${e.workerName} stimmt nicht');
      }
      if (!ids.add(e.workerId)) {
        p.add('${e.workerName} ist doppelt eingetragen');
      }
    }
    for (final m in material) {
      if (m.artikel.trim().isEmpty) p.add('Material ohne Bezeichnung');
    }
    final arbeit = {for (final e in eintraege) e.workerId: e.minutes ?? 0};
    final regieProPerson = <int, int>{};
    for (final rg in regie) {
      if (rg.beschreibung.trim().isEmpty) {
        p.add('Regiearbeit ohne Beschreibung');
      }
      if (rg.minuten <= 0) p.add('Regiearbeit ohne Stunden');
      if (!arbeit.containsKey(rg.workerId)) {
        p.add('Regie von ${rg.workerName}: hat keine Arbeitszeit im Rapport');
      }
      regieProPerson[rg.workerId] =
          (regieProPerson[rg.workerId] ?? 0) + rg.minuten;
    }
    regieProPerson.forEach((wid, mins) {
      if (arbeit.containsKey(wid) && mins > arbeit[wid]!) {
        final name = eintraege.firstWhere((e) => e.workerId == wid).workerName;
        p.add('Regie von $name ist länger als die Arbeitszeit');
      }
    });
    return p;
  }

  factory Rapport.fromJson(Map<String, dynamic> j) => Rapport(
    id: j['id'] as String,
    datum: DateTime.parse(j['datum'] as String),
    baustelleId: j['baustelle_id'] as int?,
    kunde: j['kunde'] as String,
    adresse: j['adresse'] as String,
    objekt: j['objekt'] as String,
    arbeiten: j['arbeiten'] as String,
    bemerkungen: j['bemerkungen'] as String,
    eintraege: (j['eintraege'] as List)
        .map((e) => ZeitEintrag.fromJson(e as Map<String, dynamic>))
        .toList(),
    material: (j['material'] as List)
        .map((e) => MaterialPos.fromJson(e as Map<String, dynamic>))
        .toList(),
    regie: ((j['regie'] ?? []) as List)
        .map((e) => RegieEintrag.fromJson(e as Map<String, dynamic>))
        .toList(),
    erledigt: ((j['erledigt'] ?? []) as List).cast<int>(),
    status: RapportStatus.values.byName(j['status'] as String),
    nr: j['nr'] as String?,
    fehler: j['fehler'] as String?,
    geaendert: DateTime.parse(j['geaendert'] as String),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'datum': isoDatum(datum),
    'baustelle_id': baustelleId,
    'kunde': kunde,
    'adresse': adresse,
    'objekt': objekt,
    'arbeiten': arbeiten,
    'bemerkungen': bemerkungen,
    'eintraege': eintraege.map((e) => e.toJson()).toList(),
    'material': material.map((m) => m.toJson()).toList(),
    'regie': regie.map((r) => r.toJson()).toList(),
    'erledigt': erledigt,
    'status': status.name,
    'nr': nr,
    'fehler': fehler,
    'geaendert': geaendert.toIso8601String(),
  };

  Map<String, dynamic> toApiJson() => {
    'id': id,
    'datum': isoDatum(datum),
    'baustelle_id': baustelleId,
    'kunde': kunde.trim(),
    'adresse': adresse.trim(),
    'objekt': objekt.trim(),
    'arbeiten': arbeiten.trim(),
    'bemerkungen': bemerkungen.trim(),
    'eintraege': eintraege.map((e) => e.toApiJson()).toList(),
    'material': material.map((m) => m.toJson()).toList(),
    'regie': regie.map((r) => r.toApiJson()).toList(),
    'erledigt': erledigt,
  };
}
