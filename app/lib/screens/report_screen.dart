import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../main.dart' show AppFarben;
import '../models.dart';
import '../store.dart';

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

  bool get ro => !r.bearbeitbar;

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
    if (d != null) _changed(() => r.datum = d);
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
      child: TextFormField(
        initialValue: wert,
        readOnly: ro,
        minLines: lines,
        maxLines: lines == 1 ? 1 : null,
        keyboardType: lines > 1 ? TextInputType.multiline : type,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(labelText: label),
        onChanged: (v) {
          set(v);
          _dirty = true;
        },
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

  Widget _materialZeile(MaterialPos m) {
    return Padding(
      key: ObjectKey(m),
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Expanded(
            flex: 5,
            child: TextFormField(
              initialValue: m.artikel,
              readOnly: ro,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Artikel'),
              onChanged: (v) {
                m.artikel = v;
                _dirty = true;
              },
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 2,
            child: TextFormField(
              initialValue: m.menge == 0 ? '' : _zahl(m.menge),
              readOnly: ro,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
              ],
              decoration: const InputDecoration(labelText: 'Menge'),
              onChanged: (v) {
                m.menge = double.tryParse(v.replaceAll(',', '.')) ?? 0;
                _dirty = true;
              },
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 2,
            child: TextFormField(
              initialValue: m.einheit,
              readOnly: ro,
              decoration: const InputDecoration(labelText: 'Einheit'),
              onChanged: (v) {
                m.einheit = v;
                _dirty = true;
              },
            ),
          ),
          if (!ro)
            IconButton(
              icon: const Icon(Icons.close, size: 20),
              color: AppFarben.textLeise,
              onPressed: () => _changed(() => r.material.remove(m)),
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
              _feld('Kunde', r.kunde, (v) => r.kunde = v),
              _feld('Adresse', r.adresse, (v) => r.adresse = v),
              _feld('Objekt / Baustelle', r.objekt, (v) => r.objekt = v),
              _feld(
                'Ausgeführte Arbeiten',
                r.arbeiten,
                (v) => r.arbeiten = v,
                lines: 4,
              ),
            ],
          ),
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
          _Sektion(
            titel: 'Material',
            children: [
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
    return Material(
      color: AppFarben.feld,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: const BorderSide(color: AppFarben.linie),
      ),
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppFarben.textLeise,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      wert,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: AppFarben.text,
                      ),
                    ),
                  ],
                ),
              ),
              if (icon != null)
                Icon(icon, size: 20, color: AppFarben.textLeise),
            ],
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
