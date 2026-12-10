import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../main.dart' show AppFarben;
import '../models.dart';
import '../store.dart';
import '../widgets.dart';
import '../api.dart';

import 'package:url_launcher/url_launcher.dart';

import 'baustelle_picker.dart';
import 'offerte_screen.dart';

const _pausen = [0, 15, 30, 45, 60, 75, 90, 120];

class ReportScreen extends StatefulWidget {
  final Rapport rapport;
  const ReportScreen({super.key, required this.rapport});

  @override
  State<ReportScreen> createState() => _ReportScreenState();
}

class _ReportScreenState extends State<ReportScreen> {
  final store = Store.i;
  late final Rapport r = widget.rapport;
  late final bool _istNeu = !store.rapporte.any((x) => x.id == r.id);
  bool _dirty = false;
  bool _sending = false;

  /// Material, das andere heute auf derselben Baustelle schon erfasst haben.
  List<GeteiltesMaterial>? _geteilt;
  bool _geteiltOffline = false;

  /// Offert-Positionen der gewählten Baustelle.
  List<Position>? _positionen;
  bool _hatPdf = false;
  bool _positionenOffline = false;
  bool _zeigeErledigte = false;

  bool get ro => !r.bearbeitbar;

  @override
  void initState() {
    super.initState();
    _geteiltLaden();
    _positionenLaden();
  }

  Future<void> _positionenLaden() async {
    final id = r.baustelleId;
    if (id == null) return;
    try {
      final res = await store.api.positionen(id);
      if (!mounted) return;
      setState(() {
        _positionen = res.positionen;
        _hatPdf = res.hatPdf;
        _positionenOffline = false;
        // Positionen, die inzwischen jemand anders erledigt hat, nicht nochmal melden
        if (!ro) {
          final offen = {
            for (final p in res.positionen)
              if (!p.erledigt) p.id,
          };
          r.erledigt.removeWhere((pid) => !offen.contains(pid));
        }
      });
    } on ApiException {
      if (mounted) setState(() => _positionenOffline = true);
    }
  }

  Future<void> _offerteAnsehen() async {
    try {
      final url = await store.api.offerteLink(r.baustelleId!);
      await launchUrl(url, mode: LaunchMode.externalApplication);
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  Future<void> _offerteVerwalten() async {
    final ok = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => OfferteScreen(
          baustelle: Baustelle(r.baustelleId!, r.kunde, r.adresse, r.objekt),
        ),
      ),
    );
    if (ok == true) _positionenLaden();
  }

  void _regieHinzu() {
    if (r.eintraege.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Zuerst die Arbeitszeit eintragen')),
      );
      return;
    }
    final e = r.eintraege.first;
    _changed(
      () => r.regie.add(
        RegieEintrag(workerId: e.workerId, workerName: e.workerName),
      ),
    );
  }

  Future<void> _geteiltLaden() async {
    final id = r.baustelleId;
    if (id == null || ro) return;
    try {
      final g = await store.api.baustelleMaterial(id, r.datum, r.id);
      if (!mounted) return;
      setState(() {
        _geteilt = g;
        _geteiltOffline = false;
      });
    } on ApiException {
      if (mounted) {
        setState(() {
          _geteilt = null;
          _geteiltOffline = true;
        });
      }
    }
  }

  Future<void> _baustelleWaehlen() async {
    final b = await baustelleWaehlen(context);
    if (b == null) return;
    _changed(() {
      r.baustelleId = b.id;
      r.kunde = b.kunde;
      r.adresse = b.adresse;
      r.objekt = b.objekt;
      _geteilt = null;
      _positionen = null;
      r.erledigt.clear();
    });
    _geteiltLaden();
    _positionenLaden();
  }

  void _mitbenutzen(GeteiltesMaterial g) {
    _changed(
      () => r.material.add(
        MaterialPos(
          artikel: g.artikel,
          einheit: g.einheit,
          menge: 0,
          mitbenutzt: true,
        ),
      ),
    );
  }

  void _changed(VoidCallback fn) {
    setState(fn);
    _dirty = true;
  }

  @override
  void dispose() {
    // Entwurf automatisch sichern, wenn etwas geändert wurde
    if (_dirty && r.bearbeitbar) store.speichern(r);
    super.dispose();
  }

  // ------------------------------------------------------------ Aktionen

  Future<void> _datumWaehlen() async {
    final d = await showDatePicker(
      context: context,
      initialDate: r.datum,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 30)),
    );
    if (d != null) {
      _changed(() => r.datum = d);
      _geteiltLaden();
    }
  }

  Future<String?> _zeitWaehlen(String aktuell) async {
    final m = parseHhmm(aktuell) ?? 7 * 60;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: m ~/ 60, minute: m % 60),
      initialEntryMode: TimePickerEntryMode.dial,
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    return t == null ? null : fmtHhmm(t.hour * 60 + t.minute);
  }

  Future<void> _pauseWaehlen(ZeitEintrag e) async {
    final p = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text(
                'Pause',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
              ),
            ),
            for (final min in _pausen)
              ListTile(
                title: Text(min == 0 ? 'Keine Pause' : '$min Minuten'),
                trailing: min == e.pauseMin
                    ? const Icon(Icons.check, color: AppFarben.akzent)
                    : null,
                onTap: () => Navigator.pop(c, min),
              ),
          ],
        ),
      ),
    );
    if (p != null) _changed(() => e.pauseMin = p);
  }

  void _mitarbeiterHinzu() {
    final schonDrin = r.eintraege.map((e) => e.workerId).toSet();
    final frei = store.workers.where((w) => !schonDrin.contains(w.id)).toList();
    if (frei.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Alle Mitarbeiter sind schon eingetragen'),
        ),
      );
      return;
    }
    // Zeiten vom ersten Eintrag übernehmen – meistens arbeitet man gleich lang
    final vorlage = r.eintraege.isNotEmpty ? r.eintraege.first : null;
    _changed(
      () => r.eintraege.add(
        ZeitEintrag(
          workerId: frei.first.id,
          workerName: frei.first.name,
          start: vorlage?.start ?? '07:00',
          ende: vorlage?.ende ?? '17:00',
          pauseMin: vorlage?.pauseMin ?? 60,
        ),
      ),
    );
  }

  Future<void> _speichern() async {
    await store.speichern(r);
    _dirty = false;
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Entwurf gespeichert')));
  }

  Future<void> _bestaetigen() async {
    FocusScope.of(context).unfocus();
    final probleme = r.pruefen();
    if (probleme.isNotEmpty) {
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Bitte noch ergänzen'),
          content: Text(probleme.map((p) => '• $p').join('\n')),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Rapport bestätigen?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(r.kunde, style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(fmtDatum(r.datum)),
            const SizedBox(height: 12),
            for (final e in r.eintraege)
              Row(
                children: [
                  Expanded(child: Text(e.workerName)),
                  Text('${fmtStunden(e.minutes!)} h'),
                ],
              ),
            const Divider(height: 16),
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Total',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                Text(
                  '${fmtStunden(r.totalMinutes)} h',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ],
            ),
            if (r.regie.isNotEmpty)
              Row(
                children: [
                  const Expanded(child: Text('davon Regie')),
                  Text('${fmtStunden(r.regieMinutes)} h'),
                ],
              ),
            if (r.erledigt.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  '${r.erledigt.length} Offert-Position${r.erledigt.length == 1 ? '' : 'en'} als erledigt gemeldet',
                ),
              ),
            const SizedBox(height: 12),
            const Text(
              'Danach kann der Rapport nicht mehr geändert werden.',
              style: TextStyle(color: AppFarben.textLeise),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Zurück'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Senden'),
          ),
        ],
      ),
    );
    if (ok != true) return;

    setState(() => _sending = true);
    r.status = RapportStatus.wartend;
    r.fehler = null;
    await store.speichern(r);
    _dirty = false;
    await store.warteschlangeSenden();
    if (!mounted) return;
    setState(() => _sending = false);

    final msg = switch (r.status) {
      RapportStatus.gesendet => 'Rapport Nr. ${r.nr} ist im Büro angekommen',
      RapportStatus.wartend => 'Kein Internet – wird automatisch gesendet',
      RapportStatus.entwurf => 'Server hat abgelehnt: ${r.fehler}',
    };
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    if (r.status != RapportStatus.entwurf) Navigator.of(context).pop();
  }

  // ------------------------------------------------------------ Bausteine

  Widget _feld(
    String label,
    String wert,
    void Function(String) set, {
    int lines = 1,
    TextInputType? type,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: MitLabel(
        label,
        TextFormField(
          initialValue: wert,
          readOnly: ro,
          minLines: lines,
          maxLines: lines == 1 ? 1 : null,
          keyboardType: lines > 1 ? TextInputType.multiline : type,
          textCapitalization: TextCapitalization.sentences,
          onChanged: (v) {
            set(v);
            _dirty = true;
          },
        ),
      ),
    );
  }

  Widget _eintrag(ZeitEintrag e) {
    final andere = r.eintraege
        .where((x) => x != e)
        .map((x) => x.workerId)
        .toSet();
    final optionen = store.workers
        .where((w) => !andere.contains(w.id))
        .toList();
    if (!optionen.any((w) => w.id == e.workerId)) {
      optionen.insert(0, Worker(e.workerId, e.workerName));
    }
    final mins = e.minutes;
    final fehler = Theme.of(context).colorScheme.error;

    return Column(
      key: ObjectKey(e),
      children: [
        Row(
          children: [
            Expanded(
              child: DropdownButtonHideUnderline(
                child: DropdownButton<int>(
                  value: e.workerId,
                  isExpanded: true,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: AppFarben.text,
                  ),
                  items: [
                    for (final w in optionen)
                      DropdownMenuItem(value: w.id, child: Text(w.name)),
                  ],
                  onChanged: ro
                      ? null
                      : (id) => _changed(() {
                          final w = optionen.firstWhere((w) => w.id == id);
                          e.workerId = w.id;
                          e.workerName = w.name;
                        }),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              mins == null ? 'Zeit prüfen' : '${fmtStunden(mins)} h',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: mins == null ? fehler : AppFarben.text,
              ),
            ),
            if (!ro && r.eintraege.length > 1)
              IconButton(
                icon: const Icon(Icons.close, size: 20),
                color: AppFarben.textLeise,
                tooltip: 'Entfernen',
                onPressed: () => _changed(() => r.eintraege.remove(e)),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            Expanded(
              child: _Auswahlfeld(
                label: 'Beginn',
                wert: e.start,
                onTap: ro
                    ? null
                    : () async {
                        final t = await _zeitWaehlen(e.start);
                        if (t != null) _changed(() => e.start = t);
                      },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _Auswahlfeld(
                label: 'Ende',
                wert: e.ende,
                onTap: ro
                    ? null
                    : () async {
                        final t = await _zeitWaehlen(e.ende);
                        if (t != null) _changed(() => e.ende = t);
                      },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _Auswahlfeld(
                label: 'Pause',
                wert: '${e.pauseMin} min',
                onTap: ro ? null : () => _pauseWaehlen(e),
              ),
            ),
          ],
        ),
      ],
    );
  }

  List<Widget> _geteiltBlock() {
    if (_geteiltOffline) {
      return const [
        Padding(
          padding: EdgeInsets.only(bottom: 12),
          child: Text(
            'Offline – Material der anderen auf dieser Baustelle wird geladen, '
            'sobald Internet da ist.',
            style: TextStyle(color: AppFarben.textLeise, fontSize: 13),
          ),
        ),
      ];
    }
    final g = _geteilt;
    if (g == null || g.isEmpty) return const [];
    return [
      Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 6),
        decoration: BoxDecoration(
          color: const Color(0xFFEEF3F8),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFFD5E1EC)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Heute auf dieser Baustelle schon erfasst',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 2),
            const Text(
              'Hast du davon auch gebraucht? Dann wird es nicht doppelt gezählt.',
              style: TextStyle(color: AppFarben.textLeise, fontSize: 13),
            ),
            const SizedBox(height: 6),
            for (final m in g) _geteiltZeile(m),
          ],
        ),
      ),
    ];
  }

  Widget _geteiltZeile(GeteiltesMaterial m) {
    final drin = r.material.any((x) => x.schluessel == m.schluessel);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  m.artikel,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Text(
                  '${fmtMenge(m.menge)} ${m.einheit} · ${m.von.join(', ')}',
                  style: const TextStyle(
                    color: AppFarben.textLeise,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
          if (drin)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                children: [
                  Icon(Icons.check, size: 18, color: AppFarben.ok),
                  SizedBox(width: 4),
                  Text(
                    'Übernommen',
                    style: TextStyle(
                      color: AppFarben.ok,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            )
          else
            OutlinedButton(
              onPressed: () => _mitbenutzen(m),
              child: const Text('Auch gebraucht'),
            ),
        ],
      ),
    );
  }

  Widget _entfernen(MaterialPos m) => IconButton(
    icon: const Icon(Icons.close, size: 20),
    color: AppFarben.textLeise,
    tooltip: 'Entfernen',
    onPressed: () => _changed(() => r.material.remove(m)),
  );

  Widget _mengeFeld(
    MaterialPos m, {
    required String label,
    String? suffix,
    String? hint,
  }) {
    return MitLabel(
      label,
      TextFormField(
        initialValue: m.menge == 0 ? '' : _zahl(m.menge),
        readOnly: ro,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [
          FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
        ],
        decoration: InputDecoration(suffixText: suffix, hintText: hint),
        onChanged: (v) {
          m.menge = double.tryParse(v.replaceAll(',', '.')) ?? 0;
          _dirty = true;
        },
      ),
    );
  }

  /// Material, das ein anderer schon erfasst hat: nur die zusätzliche Menge.
  Widget _gemeinsamZeile(MaterialPos m) {
    return Padding(
      key: ObjectKey(m),
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  m.artikel,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const Text(
                  'Gemeinsam genutzt',
                  style: TextStyle(color: AppFarben.akzent, fontSize: 13),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 118,
            child: _mengeFeld(
              m,
              label: 'Zusätzlich',
              suffix: m.einheit,
              hint: '0',
            ),
          ),
          if (!ro) _entfernen(m),
        ],
      ),
    );
  }

  Widget _regieSchalter(MaterialPos m) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: FilterChip(
      label: const Text('Regie'),
      selected: m.regie,
      showCheckmark: true,
      onSelected: ro ? null : (v) => _changed(() => m.regie = v),
    ),
  );

  List<Widget> _offerteBlock() {
    final tt = const TextStyle(color: AppFarben.textLeise, fontSize: 13);
    final knoepfe = Wrap(
      spacing: 4,
      children: [
        if (_hatPdf)
          TextButton.icon(
            onPressed: _offerteAnsehen,
            icon: const Icon(Icons.picture_as_pdf_outlined, size: 20),
            label: const Text('Offerte ansehen'),
          ),
        if (store.me?.admin ?? false)
          TextButton.icon(
            onPressed: _offerteVerwalten,
            icon: const Icon(Icons.edit_note, size: 20),
            label: Text(
              _positionen?.isEmpty ?? true
                  ? 'Offerte hinterlegen'
                  : 'Offerte bearbeiten',
            ),
          ),
      ],
    );
    if (_positionenOffline) {
      return [
        Text(
          'Offline – die Offerte wird geladen, sobald Internet da ist.',
          style: tt,
        ),
      ];
    }
    final pos = _positionen;
    if (pos == null) return [Text('Offerte wird geladen …', style: tt)];
    if (pos.isEmpty) {
      return [
        Text('Für diese Baustelle ist keine Offerte hinterlegt.', style: tt),
        knoepfe,
      ];
    }
    final offen = pos.where((p) => !p.erledigt).toList();
    final fertig = pos.where((p) => p.erledigt).toList();
    // Gesendeter Rapport: nur zeigen, was mit diesem Rapport erledigt wurde
    if (ro) {
      final hier = pos.where((p) => r.erledigt.contains(p.id)).toList();
      return [
        if (hier.isEmpty)
          Text('Keine Offert-Positionen als erledigt gemeldet.', style: tt),
        for (final p in hier) _positionZeile(p, gemeldet: true),
        knoepfe,
      ];
    }
    return [
      Text(
        offen.isEmpty
            ? 'Alle ${pos.length} Positionen sind erledigt.'
            : 'Hake ab, was mit diesem Rapport fertig wird. '
                  '${fertig.length} von ${pos.length} schon erledigt.',
        style: tt,
      ),
      const SizedBox(height: 4),
      for (final p in offen) _positionZeile(p),
      if (fertig.isNotEmpty)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => setState(() => _zeigeErledigte = !_zeigeErledigte),
            child: Text(
              _zeigeErledigte
                  ? 'Erledigte ausblenden'
                  : '${fertig.length} erledigte anzeigen',
            ),
          ),
        ),
      if (_zeigeErledigte)
        for (final p in fertig) _positionZeile(p),
      knoepfe,
    ];
  }

  Widget _positionZeile(Position p, {bool gemeldet = false}) {
    final abgehakt = r.erledigt.contains(p.id);
    final schonFertig = p.erledigt && !abgehakt;
    final details = [
      if (p.mengeText.isNotEmpty) p.mengeText,
      if (schonFertig)
        'erledigt ${_kurzDatum(p.erledigtAm!)}${p.erledigtVon != null ? ' · ${p.erledigtVon}' : ''}',
    ].join(' · ');
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: ro || schonFertig
          ? null
          : () => _changed(
              () => abgehakt ? r.erledigt.remove(p.id) : r.erledigt.add(p.id),
            ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              abgehakt || gemeldet || schonFertig
                  ? Icons.check_box
                  : Icons.check_box_outline_blank,
              color: schonFertig
                  ? AppFarben.ok.withValues(alpha: 0.6)
                  : (abgehakt || gemeldet
                        ? AppFarben.akzent
                        : AppFarben.textLeise),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    p.nr.isEmpty ? p.text : '${p.nr}  ${p.text}',
                    style: TextStyle(
                      fontWeight: FontWeight.w500,
                      color: schonFertig ? AppFarben.textLeise : AppFarben.text,
                    ),
                  ),
                  if (details.isNotEmpty)
                    Text(
                      details,
                      style: TextStyle(
                        fontSize: 13,
                        color: schonFertig ? AppFarben.ok : AppFarben.textLeise,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _regieBlock() {
    final teile = <Widget>[
      const Text(
        'Arbeiten, die nicht in der Offerte sind – werden nach Aufwand verrechnet. '
        'Die Stunden gehören zur Arbeitszeit oben.',
        style: TextStyle(color: AppFarben.textLeise, fontSize: 13),
      ),
      const SizedBox(height: 10),
    ];
    for (var i = 0; i < r.regie.length; i++) {
      if (i > 0) {
        teile.add(
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Divider(),
          ),
        );
      }
      teile.add(_regieKarte(r.regie[i]));
    }
    if (r.regie.isNotEmpty) {
      teile.add(
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Text(
            'Total Regie ${fmtStunden(r.regieMinutes)} h',
            textAlign: TextAlign.right,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
      );
    }
    if (!ro) teile.add(_plusKnopf('Regiearbeit hinzufügen', _regieHinzu));
    return teile;
  }

  Widget _regieKarte(RegieEintrag rg) {
    final leute = [
      for (final e in r.eintraege) Worker(e.workerId, e.workerName),
      if (!r.eintraege.any((e) => e.workerId == rg.workerId))
        Worker(rg.workerId, rg.workerName),
    ];
    return Column(
      key: ObjectKey(rg),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MitLabel(
          'Was wurde gemacht',
          TextFormField(
            initialValue: rg.beschreibung,
            readOnly: ro,
            minLines: 1,
            maxLines: null,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              hintText: 'z.B. zusätzliche Risse im Gang gespachtelt',
            ),
            onChanged: (v) {
              rg.beschreibung = v;
              _dirty = true;
            },
          ),
        ),
        const SizedBox(height: 10),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: MitLabel(
                'Wer',
                InputDecorator(
                  decoration: const InputDecoration(
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<int>(
                      value: rg.workerId,
                      isExpanded: true,
                      items: [
                        for (final w in leute)
                          DropdownMenuItem(value: w.id, child: Text(w.name)),
                      ],
                      onChanged: ro
                          ? null
                          : (id) => _changed(() {
                              final w = leute.firstWhere((w) => w.id == id);
                              rg.workerId = w.id;
                              rg.workerName = w.name;
                            }),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 104,
              child: MitLabel(
                'Stunden',
                TextFormField(
                  initialValue: rg.minuten == 0
                      ? ''
                      : fmtMenge(rg.minuten / 60),
                  readOnly: ro,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                  ],
                  decoration: const InputDecoration(hintText: '1.5'),
                  onChanged: (v) => _changed(() {
                    final h = double.tryParse(v.replaceAll(',', '.')) ?? 0;
                    rg.minuten = (h * 60).round();
                  }),
                ),
              ),
            ),
            if (!ro)
              IconButton(
                icon: const Icon(Icons.close, size: 20),
                color: AppFarben.textLeise,
                tooltip: 'Entfernen',
                onPressed: () => _changed(() => r.regie.remove(rg)),
              ),
          ],
        ),
      ],
    );
  }

  String _kurzDatum(String iso) {
    final d = DateTime.tryParse(iso);
    return d == null
        ? iso
        : '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.';
  }

  /// Eigenes Material: Artikel oben, Menge + Einheit darunter.
  Widget _materialZeile(MaterialPos m) {
    if (m.mitbenutzt) return _gemeinsamZeile(m);
    return Padding(
      key: ObjectKey(m),
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: MitLabel(
                  'Artikel',
                  TextFormField(
                    initialValue: m.artikel,
                    readOnly: ro,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                      hintText: 'z.B. Dispersion weiss',
                    ),
                    onChanged: (v) {
                      m.artikel = v;
                      _dirty = true;
                    },
                  ),
                ),
              ),
              if (!ro) _entfernen(m),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(child: _mengeFeld(m, label: 'Menge')),
              const SizedBox(width: 8),
              Expanded(
                child: MitLabel(
                  'Einheit',
                  TextFormField(
                    initialValue: m.einheit,
                    readOnly: ro,
                    decoration: const InputDecoration(hintText: 'l, kg, Stk'),
                    onChanged: (v) {
                      m.einheit = v;
                      _dirty = true;
                    },
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _regieSchalter(m),
            ],
          ),
        ],
      ),
    );
  }

  String _zahl(double d) =>
      d == d.roundToDouble() ? d.toInt().toString() : d.toString();

  Widget _plusKnopf(String text, VoidCallback onTap) => Align(
    alignment: Alignment.centerLeft,
    child: TextButton.icon(
      onPressed: onTap,
      icon: const Icon(Icons.add, size: 20),
      label: Text(text),
    ),
  );

  // ------------------------------------------------------------ UI

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final titel = switch (r.status) {
      RapportStatus.gesendet => 'Rapport Nr. ${r.nr}',
      RapportStatus.wartend => 'Rapport (wartet)',
      RapportStatus.entwurf => _istNeu ? 'Neuer Rapport' : 'Rapport bearbeiten',
    };

    final zeitZeilen = <Widget>[];
    for (var i = 0; i < r.eintraege.length; i++) {
      if (i > 0) {
        zeitZeilen.add(
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Divider(),
          ),
        );
      }
      zeitZeilen.add(_eintrag(r.eintraege[i]));
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(titel),
        actions: [
          if (!ro)
            TextButton(onPressed: _speichern, child: const Text('Speichern')),
          const SizedBox(width: 8),
        ],
      ),
      bottomNavigationBar: _UntereLeiste(
        minuten: r.totalMinutes,
        knopf: ro
            ? null
            : FilledButton(
                onPressed: _sending ? null : _bestaetigen,
                child: _sending
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text('Bestätigen & senden'),
              ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: [
          if (r.fehler != null && r.bearbeitbar)
            _Banner(
              farbe: cs.errorContainer,
              icon: Icons.error_outline,
              text: 'Vom Server abgelehnt: ${r.fehler}',
            ),
          if (r.status == RapportStatus.wartend)
            const _Banner(
              farbe: Color(0xFFFFF6E5),
              icon: Icons.cloud_upload_outlined,
              text: 'Bestätigt – wird gesendet, sobald Internet da ist.',
            ),
          if (r.status == RapportStatus.gesendet)
            const _Banner(
              farbe: Color(0xFFE8F3EC),
              icon: Icons.check_circle_outline,
              text: 'Im Büro angekommen.',
            ),
          _Sektion(
            titel: 'Auftrag',
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _Auswahlfeld(
                  label: 'Datum',
                  wert: fmtDatum(r.datum),
                  icon: Icons.calendar_today_outlined,
                  onTap: ro ? null : _datumWaehlen,
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: _Auswahlfeld(
                  label: 'Baustelle',
                  wert: r.kunde.isEmpty ? 'Baustelle wählen' : r.kunde,
                  icon: Icons.home_work_outlined,
                  onTap: ro ? null : _baustelleWaehlen,
                ),
              ),
              if (r.objekt.isNotEmpty || r.adresse.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                  child: Text(
                    [
                      r.objekt,
                      r.adresse,
                    ].where((t) => t.isNotEmpty).join(' · '),
                    style: const TextStyle(color: AppFarben.textLeise),
                  ),
                )
              else
                const SizedBox(height: 6),
              _feld(
                'Ausgeführte Arbeiten',
                r.arbeiten,
                (v) => r.arbeiten = v,
                lines: 4,
              ),
            ],
          ),
          if (r.baustelleId != null)
            _Sektion(titel: 'Arbeiten laut Offerte', children: _offerteBlock()),
          _Sektion(
            titel: 'Arbeitszeit',
            children: [
              ...zeitZeilen,
              if (!ro) ...[
                const SizedBox(height: 8),
                _plusKnopf('Mitarbeiter hinzufügen', _mitarbeiterHinzu),
              ],
            ],
          ),
          if (!ro || r.regie.isNotEmpty)
            _Sektion(titel: 'Regiearbeiten', children: _regieBlock()),
          _Sektion(
            titel: 'Material',
            children: [
              if (!ro && r.baustelleId != null) ..._geteiltBlock(),
              if (r.material.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(bottom: 4),
                  child: Text(
                    'Kein Material erfasst',
                    style: TextStyle(color: AppFarben.textLeise),
                  ),
                ),
              for (final m in r.material) _materialZeile(m),
              if (!ro)
                _plusKnopf(
                  'Material hinzufügen',
                  () => _changed(() => r.material.add(MaterialPos())),
                ),
            ],
          ),
          _Sektion(
            titel: 'Bemerkungen',
            children: [
              _feld(
                'Bemerkungen (optional)',
                r.bemerkungen,
                (v) => r.bemerkungen = v,
                lines: 2,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- Widgets

class _Sektion extends StatelessWidget {
  final String titel;
  final List<Widget> children;
  const _Sektion({required this.titel, required this.children});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
          child: Text(
            titel.toUpperCase(),
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: AppFarben.textLeise,
              letterSpacing: 0.8,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            ),
          ),
        ),
      ],
    );
  }
}

/// Feld zum Antippen (Datum, Zeit, Pause) – sieht aus wie ein Eingabefeld.
class _Auswahlfeld extends StatelessWidget {
  final String label;
  final String wert;
  final IconData? icon;
  final VoidCallback? onTap;
  const _Auswahlfeld({
    required this.label,
    required this.wert,
    this.icon,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(10);
    return MitLabel(
      label,
      Material(
        color: AppFarben.feld,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: const BorderSide(color: AppFarben.linie),
        ),
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    wert,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: AppFarben.text,
                    ),
                  ),
                ),
                if (icon != null)
                  Icon(icon, size: 20, color: AppFarben.textLeise),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  final Color farbe;
  final IconData icon;
  final String text;
  const _Banner({required this.farbe, required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: farbe,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(icon, size: 20),
          const SizedBox(width: 10),
          Expanded(child: Text(text)),
        ],
      ),
    );
  }
}

class _UntereLeiste extends StatelessWidget {
  final int minuten;
  final Widget? knopf;
  const _UntereLeiste({required this.minuten, this.knopf});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: AppFarben.linie)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 16, 12),
          child: Row(
            children: [
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Total',
                    style: TextStyle(fontSize: 12, color: AppFarben.textLeise),
                  ),
                  Text(
                    '${fmtStunden(minuten)} h',
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              const Spacer(),
              ?knopf,
            ],
          ),
        ),
      ),
    );
  }
}
