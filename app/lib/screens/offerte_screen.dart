import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../main.dart' show AppFarben;
import '../models.dart';
import '../store.dart';
import '../widgets.dart';

/// Für den Chef: Offerte-PDF hochladen und die Positionen prüfen/korrigieren.
class OfferteScreen extends StatefulWidget {
  final Baustelle baustelle;
  const OfferteScreen({super.key, required this.baustelle});

  @override
  State<OfferteScreen> createState() => _OfferteScreenState();
}

class _OfferteScreenState extends State<OfferteScreen> {
  final store = Store.i;
  List<Position> _liste = [];
  bool _laden = true;
  bool _busy = false;
  bool _geaendert = false;
  bool _hatPdf = false;
  String? _hinweis;

  @override
  void initState() {
    super.initState();
    _holen();
  }

  Future<void> _holen() async {
    try {
      final r = await store.api.positionen(widget.baustelle.id);
      _liste = r.positionen;
      _hatPdf = r.hatPdf;
    } on ApiException catch (e) {
      _hinweis = e.message;
    }
    if (mounted) setState(() => _laden = false);
  }

  void _meldung(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _hochladen() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['pdf'],
      dialogTitle: 'Offerte (PDF) wählen',
    );
    if (files.isEmpty) return;
    setState(() => _busy = true);
    try {
      final bytes = await files.first.readAsBytes();
      final vorschlag = await store.api.offerteHochladen(
        widget.baustelle.id,
        bytes,
      );
      if (!mounted) return;
      setState(() {
        _hatPdf = true;
        _hinweis = vorschlag.isEmpty
            ? 'Im PDF wurden keine Positionen erkannt. Du kannst sie unten von Hand eintragen.'
            : '${vorschlag.length} Positionen aus dem PDF gelesen. Bitte kurz prüfen und speichern.';
        if (vorschlag.isNotEmpty) {
          _liste = vorschlag;
          _geaendert = true;
        }
      });
    } on ApiException catch (e) {
      _meldung(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _speichern() async {
    FocusScope.of(context).unfocus();
    final leer = _liste.where((p) => p.text.trim().isEmpty).length;
    if (leer > 0) {
      _meldung('$leer Position(en) ohne Text – bitte ausfüllen oder löschen.');
      return;
    }
    setState(() => _busy = true);
    try {
      _liste = await store.api.positionenSpeichern(widget.baustelle.id, _liste);
      _geaendert = false;
      if (!mounted) return;
      _meldung('Offerte gespeichert – alle sehen jetzt die Positionen.');
      Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      _meldung(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _neu() => setState(() {
    _liste.add(Position());
    _geaendert = true;
  });

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final erledigt = _liste.where((p) => p.erledigt).length;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Offerte'),
        actions: [
          TextButton(
            onPressed: _busy || !_geaendert ? null : _speichern,
            child: const Text('Speichern'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: _laden
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
              children: [
                Text(
                  widget.baustelle.titel,
                  style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
                if (widget.baustelle.adresse.isNotEmpty)
                  Text(
                    widget.baustelle.adresse,
                    style: const TextStyle(color: AppFarben.textLeise),
                  ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: _busy ? null : _hochladen,
                  icon: _busy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.upload_file),
                  label: Text(
                    _hatPdf
                        ? 'Neue Offerte (PDF) hochladen'
                        : 'Offerte (PDF) hochladen',
                  ),
                ),
                if (_hinweis != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEEF3F8),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(_hinweis!),
                  ),
                ],
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 24, 4, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'POSITIONEN (${_liste.length})',
                          style: tt.labelMedium?.copyWith(
                            color: AppFarben.textLeise,
                            letterSpacing: 0.8,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (erledigt > 0)
                        Text(
                          '$erledigt erledigt',
                          style: const TextStyle(
                            color: AppFarben.ok,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                    ],
                  ),
                ),
                for (var i = 0; i < _liste.length; i++) _positionKarte(i),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _neu,
                    icon: const Icon(Icons.add),
                    label: const Text('Position hinzufügen'),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _positionKarte(int i) {
    final p = _liste[i];
    void geaendert() {
      if (!_geaendert) setState(() => _geaendert = true);
    }

    return Padding(
      key: ObjectKey(p),
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 4, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  SizedBox(
                    width: 84,
                    child: MitLabel(
                      'Pos.',
                      TextFormField(
                        initialValue: p.nr,
                        onChanged: (v) {
                          p.nr = v;
                          geaendert();
                        },
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: p.erledigt
                        ? Padding(
                            padding: const EdgeInsets.only(bottom: 14),
                            child: Text(
                              'erledigt ${_datum(p.erledigtAm!)}${p.erledigtVon != null ? ' · ${p.erledigtVon}' : ''}',
                              style: const TextStyle(
                                color: AppFarben.ok,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          )
                        : const SizedBox(),
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline),
                    color: AppFarben.textLeise,
                    tooltip: 'Position löschen',
                    onPressed: () => setState(() {
                      _liste.removeAt(i);
                      _geaendert = true;
                    }),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: MitLabel(
                  'Arbeit',
                  TextFormField(
                    initialValue: p.text,
                    minLines: 1,
                    maxLines: null,
                    textCapitalization: TextCapitalization.sentences,
                    onChanged: (v) {
                      p.text = v;
                      geaendert();
                    },
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: Row(
                  children: [
                    Expanded(
                      child: MitLabel(
                        'Menge',
                        TextFormField(
                          initialValue: p.menge == null
                              ? ''
                              : fmtMenge(p.menge!),
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          inputFormatters: [
                            FilteringTextInputFormatter.allow(
                              RegExp(r'[0-9.,]'),
                            ),
                          ],
                          onChanged: (v) {
                            p.menge = double.tryParse(v.replaceAll(',', '.'));
                            geaendert();
                          },
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: MitLabel(
                        'Einheit',
                        TextFormField(
                          initialValue: p.einheit,
                          decoration: const InputDecoration(
                            hintText: 'm2, Stk, Pausch',
                          ),
                          onChanged: (v) {
                            p.einheit = v;
                            geaendert();
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _datum(String iso) {
  final d = DateTime.tryParse(iso);
  return d == null
      ? iso
      : '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';
}
