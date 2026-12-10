import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../main.dart' show AppFarben;
import '../models.dart';
import '../store.dart';
import 'report_screen.dart';
import 'setup_screen.dart';

const _monate = [
  'Januar',
  'Februar',
  'März',
  'April',
  'Mai',
  'Juni',
  'Juli',
  'August',
  'September',
  'Oktober',
  'November',
  'Dezember',
];

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  final store = Store.i;
  int? _minuten;
  int? _tage;
  bool _offline = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _aktualisieren();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _aktualisieren();
  }

  String get _monatKey {
    final n = DateTime.now();
    return '${n.year}-${n.month.toString().padLeft(2, '0')}';
  }

  Future<void> _aktualisieren() async {
    final gesendet = await store.warteschlangeSenden();
    try {
      final m = await store.api.stundenMonat(_monatKey);
      await store.workersAktualisieren();
      await store.baustellenAktualisieren();
      _offline = false;
      _minuten = m.minuten;
      _tage = m.tage;
    } on ApiException catch (e) {
      _offline = e.retry;
      if (e.message == 'Zugangscode ungültig' && mounted) {
        _meldung('Zugangscode ungültig – bitte neu anmelden');
      }
    }
    if (!mounted) return;
    setState(() {});
    if (gesendet > 0) {
      _meldung(
        '$gesendet Rapport${gesendet == 1 ? '' : 'e'} ins Büro gesendet',
      );
    }
  }

  void _meldung(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _oeffnen(Rapport r) async {
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => ReportScreen(rapport: r)));
    if (mounted) _aktualisieren();
  }

  Future<void> _loeschen(Rapport r) async {
    await store.loeschen(r);
    if (mounted) setState(() {});
  }

  void _neu() {
    final me = store.me!;
    _oeffnen(
      Rapport(
        eintraege: [ZeitEintrag(workerId: me.id, workerName: me.name)],
      ),
    );
  }

  Future<void> _abmelden() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Abmelden?'),
        content: Text(
          store.wartend.isEmpty
              ? 'Entwürfe bleiben auf dem Handy gespeichert.'
              : 'Achtung: ${store.wartend.length} Rapport(e) sind noch nicht gesendet.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Abmelden'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await store.abmelden();
    if (!mounted) return;
    Navigator.of(
      context,
    ).pushReplacement(MaterialPageRoute(builder: (_) => const SetupScreen()));
  }

  @override
  Widget build(BuildContext context) {
    final sortiert = [...store.rapporte]
      ..sort((a, b) {
        final c = b.datum.compareTo(a.datum);
        return c != 0 ? c : b.geaendert.compareTo(a.geaendert);
      });
    final offen = sortiert
        .where((r) => r.status != RapportStatus.gesendet)
        .toList();
    final gesendet = sortiert
        .where((r) => r.status == RapportStatus.gesendet)
        .toList();
    final wartend = store.wartend.length;
    final now = DateTime.now();
    final tt = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 64,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Rapporte'),
            Text(
              store.demo
                  ? '${store.me?.name ?? ''} · Demo'
                  : store.me?.name ?? '',
              style: tt.bodyMedium?.copyWith(color: AppFarben.textLeise),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: 'Abmelden',
            onPressed: _abmelden,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _neu,
        icon: const Icon(Icons.add),
        label: const Text('Neuer Rapport'),
      ),
      body: RefreshIndicator(
        onRefresh: _aktualisieren,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
          children: [
            // Monatsübersicht
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${_monate[now.month - 1]} ${now.year}',
                            style: tt.bodyMedium?.copyWith(
                              color: AppFarben.textLeise,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _minuten == null
                                ? '– h'
                                : '${fmtStunden(_minuten!)} h',
                            style: tt.headlineMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          _tage == null ? '' : '$_tage Arbeitstage',
                          style: tt.bodyMedium?.copyWith(
                            color: AppFarben.textLeise,
                          ),
                        ),
                        if (_offline)
                          Text(
                            'offline',
                            style: tt.bodySmall?.copyWith(
                              color: AppFarben.warten,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (wartend > 0) ...[
              const SizedBox(height: 12),
              _Hinweis(
                text:
                    '$wartend Rapport${wartend == 1 ? '' : 'e'} warten aufs Senden. '
                    'Wird automatisch gesendet, sobald Internet da ist.',
                onRetry: _aktualisieren,
              ),
            ],
            if (sortiert.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 48),
                child: Column(
                  children: [
                    const Icon(
                      Icons.description_outlined,
                      size: 40,
                      color: AppFarben.textLeise,
                    ),
                    const SizedBox(height: 12),
                    Text('Noch keine Rapporte', style: tt.titleMedium),
                    const SizedBox(height: 4),
                    Text(
                      'Tippe auf «Neuer Rapport», um zu beginnen.',
                      style: tt.bodyMedium?.copyWith(
                        color: AppFarben.textLeise,
                      ),
                    ),
                  ],
                ),
              ),
            if (offen.isNotEmpty)
              _Abschnitt(
                titel: 'Offen',
                rapporte: offen,
                onOpen: _oeffnen,
                onDelete: _loeschen,
              ),
            if (gesendet.isNotEmpty)
              _Abschnitt(
                titel: 'Gesendet',
                rapporte: gesendet,
                onOpen: _oeffnen,
                onDelete: _loeschen,
              ),
          ],
        ),
      ),
    );
  }
}

class _Hinweis extends StatelessWidget {
  final String text;
  final VoidCallback onRetry;
  const _Hinweis({required this.text, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF6E5),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFF2DDB3)),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.cloud_upload_outlined,
            color: AppFarben.warten,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(text)),
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: onRetry,
            tooltip: 'Jetzt senden',
          ),
        ],
      ),
    );
  }
}

class _Abschnitt extends StatelessWidget {
  final String titel;
  final List<Rapport> rapporte;
  final void Function(Rapport) onOpen;
  final Future<void> Function(Rapport) onDelete;
  const _Abschnitt({
    required this.titel,
    required this.rapporte,
    required this.onOpen,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final zeilen = <Widget>[];
    for (var i = 0; i < rapporte.length; i++) {
      if (i > 0) zeilen.add(const Divider(indent: 16));
      zeilen.add(
        _RapportZeile(
          rapport: rapporte[i],
          onTap: () => onOpen(rapporte[i]),
          onDelete: () => onDelete(rapporte[i]),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 24, 4, 8),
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
          clipBehavior: Clip.antiAlias,
          child: Column(children: zeilen),
        ),
      ],
    );
  }
}

class _RapportZeile extends StatelessWidget {
  final Rapport rapport;
  final VoidCallback onTap;
  final Future<void> Function() onDelete;
  const _RapportZeile({
    required this.rapport,
    required this.onTap,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final r = rapport;
    final tt = Theme.of(context).textTheme;
    final (label, farbe) = switch (r.status) {
      RapportStatus.entwurf when r.fehler != null => (
        'Abgelehnt',
        Theme.of(context).colorScheme.error,
      ),
      RapportStatus.entwurf => ('Entwurf', AppFarben.textLeise),
      RapportStatus.wartend => ('Wartet', AppFarben.warten),
      RapportStatus.gesendet => ('Nr. ${r.nr}', AppFarben.ok),
    };
    final details = [
      fmtDatum(r.datum),
      if (r.objekt.isNotEmpty) r.objekt,
    ].join(' · ');

    final zeile = InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    r.kunde.isEmpty ? 'Ohne Kunde' : r.kunde,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tt.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    details,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tt.bodyMedium?.copyWith(color: AppFarben.textLeise),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '${fmtStunden(r.totalMinutes)} h',
                  style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  style: tt.bodySmall?.copyWith(
                    color: farbe,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );

    if (!r.bearbeitbar) return zeile;
    return Dismissible(
      key: ValueKey(r.id),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 24),
        color: Theme.of(context).colorScheme.errorContainer,
        child: const Icon(Icons.delete_outline),
      ),
      confirmDismiss: (_) => showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Entwurf löschen?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Abbrechen'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Löschen'),
            ),
          ],
        ),
      ),
      onDismissed: (_) => onDelete(),
      child: zeile,
    );
  }
}
