import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../main.dart' show AppFarben;
import '../models.dart';
import '../store.dart';
import '../widgets.dart';

/// Baustelle aus der Liste wählen oder neu anlegen. Gibt die gewählte Baustelle zurück.
Future<Baustelle?> baustelleWaehlen(BuildContext context) {
  return showModalBottomSheet<Baustelle>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => const _BaustellePicker(),
  );
}

class _BaustellePicker extends StatefulWidget {
  const _BaustellePicker();

  @override
  State<_BaustellePicker> createState() => _BaustellePickerState();
}

class _BaustellePickerState extends State<_BaustellePicker> {
  final store = Store.i;
  String _suche = '';

  @override
  void initState() {
    super.initState();
    store
        .baustellenAktualisieren()
        .then((_) {
          if (mounted) setState(() {});
        })
        .catchError((_) {
          /* offline: gespeicherte Liste reicht */
        });
  }

  Future<void> _waehlen(Baustelle b) async {
    await store.baustelleMerken(b);
    if (mounted) Navigator.pop(context, b);
  }

  Future<void> _neu() async {
    final b = await showDialog<Baustelle>(
      context: context,
      builder: (_) => _NeueBaustelleDialog(vorschlag: _suche),
    );
    if (b != null) await _waehlen(b);
  }

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final q = normText(_suche);
    final liste = store.baustellen
        .where(
          (b) =>
              q.isEmpty ||
              normText('${b.kunde} ${b.objekt} ${b.adresse}').contains(q),
        )
        .toList();

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      builder: (context, scroll) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Baustelle wählen',
                    style: tt.titleLarge?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                TextButton.icon(
                  onPressed: _neu,
                  icon: const Icon(Icons.add),
                  label: const Text('Neu'),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              decoration: const InputDecoration(
                hintText: 'Suchen (Kunde, Objekt, Adresse)',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (v) => setState(() => _suche = v),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: liste.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      children: [
                        Text(
                          store.baustellen.isEmpty
                              ? 'Noch keine Baustellen.'
                              : 'Keine Baustelle gefunden.',
                          style: tt.bodyLarge,
                        ),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: _neu,
                          icon: const Icon(Icons.add),
                          label: const Text('Neue Baustelle anlegen'),
                        ),
                      ],
                    ),
                  )
                : ListView.separated(
                    controller: scroll,
                    itemCount: liste.length,
                    separatorBuilder: (_, _) => const Divider(indent: 16),
                    itemBuilder: (_, i) {
                      final b = liste[i];
                      final details = [
                        b.objekt,
                        b.adresse,
                      ].where((t) => t.isNotEmpty).join(' · ');
                      return ListTile(
                        title: Text(
                          b.kunde,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: details.isEmpty
                            ? null
                            : Text(
                                details,
                                style: const TextStyle(
                                  color: AppFarben.textLeise,
                                ),
                              ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _waehlen(b),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _NeueBaustelleDialog extends StatefulWidget {
  final String vorschlag;
  const _NeueBaustelleDialog({required this.vorschlag});

  @override
  State<_NeueBaustelleDialog> createState() => _NeueBaustelleDialogState();
}

class _NeueBaustelleDialogState extends State<_NeueBaustelleDialog> {
  late final _kunde = TextEditingController(text: widget.vorschlag.trim());
  final _adresse = TextEditingController();
  final _objekt = TextEditingController();
  bool _busy = false;
  String? _fehler;

  @override
  void dispose() {
    _kunde.dispose();
    _adresse.dispose();
    _objekt.dispose();
    super.dispose();
  }

  Future<void> _speichern() async {
    if (_kunde.text.trim().isEmpty) {
      setState(() => _fehler = 'Kunde fehlt');
      return;
    }
    setState(() {
      _busy = true;
      _fehler = null;
    });
    try {
      final b = await Store.i.api.baustelleAnlegen(
        _kunde.text,
        _adresse.text,
        _objekt.text,
      );
      if (mounted) Navigator.pop(context, b);
    } on ApiException catch (e) {
      setState(
        () => _fehler = e.retry
            ? 'Neue Baustellen brauchen Internet. Bitte später nochmal.'
            : e.message,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Neue Baustelle'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            MitLabel(
              'Kunde',
              TextField(
                controller: _kunde,
                decoration: const InputDecoration(
                  hintText: 'z.B. Familie Muster',
                ),
                textCapitalization: TextCapitalization.words,
              ),
            ),
            const SizedBox(height: 12),
            MitLabel(
              'Objekt',
              TextField(
                controller: _objekt,
                decoration: const InputDecoration(
                  hintText: 'z.B. EFH, Treppenhaus',
                ),
                textCapitalization: TextCapitalization.sentences,
              ),
            ),
            const SizedBox(height: 12),
            MitLabel(
              'Adresse',
              TextField(
                controller: _adresse,
                textCapitalization: TextCapitalization.words,
              ),
            ),
            if (_fehler != null) ...[
              const SizedBox(height: 12),
              Text(
                _fehler!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Abbrechen'),
        ),
        FilledButton(
          onPressed: _busy ? null : _speichern,
          child: const Text('Anlegen'),
        ),
      ],
    );
  }
}
