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
  const Worker(this.id, this.name);

  factory Worker.fromJson(Map<String, dynamic> j) =>
      Worker(j['id'] as int, j['name'] as String);
  Map<String, dynamic> toJson() => {'id': id, 'name': name};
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

  MaterialPos({
    this.artikel = '',
    this.menge = 0,
    this.einheit = '',
    this.mitbenutzt = false,
  });

  String get schluessel => '${normText(artikel)}|${normText(einheit)}';

  factory MaterialPos.fromJson(Map<String, dynamic> j) => MaterialPos(
    artikel: j['artikel'] as String,
    menge: (j['menge'] as num).toDouble(),
    einheit: (j['einheit'] ?? '') as String,
    mitbenutzt: (j['mitbenutzt'] ?? false) as bool,
  );

  Map<String, dynamic> toJson() => {
    'artikel': artikel,
    'menge': menge,
    'einheit': einheit,
    'mitbenutzt': mitbenutzt,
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
    this.status = RapportStatus.entwurf,
    this.nr,
    this.fehler,
    DateTime? geaendert,
  }) : id = id ?? const Uuid().v4(),
       datum = datum ?? DateTime.now(),
       eintraege = eintraege ?? [],
       material = material ?? [],
       geaendert = geaendert ?? DateTime.now();

  int get totalMinutes => eintraege.fold(0, (sum, e) => sum + (e.minutes ?? 0));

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
  };
}
