import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../main.dart' show AppFarben;
import '../store.dart';
import 'home_screen.dart';

class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key});

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  final _server = TextEditingController(
    text: Store.i.server.isEmpty || Store.i.demo
        ? kStandardServer
        : Store.i.server,
  );
  bool _andererServer = false;
  final _code = TextEditingController();
  bool _busy = false;
  String? _fehler;

  Future<void> _verbinden() async {
    setState(() {
      _busy = true;
      _fehler = null;
    });
    try {
      await Store.i.anmelden(_server.text, _code.text);
      if (!mounted) return;
      Navigator.of(
        context,
      ).pushReplacement(MaterialPageRoute(builder: (_) => const HomeScreen()));
    } on ApiException catch (e) {
      setState(() => _fehler = e.message);
    } on FormatException {
      setState(() => _fehler = 'Serveradresse ungültig');
    } catch (e) {
      setState(() => _fehler = 'Fehler: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _demo() async {
    await Store.i.demoStarten();
    if (!mounted) return;
    Navigator.of(context)
        .pushReplacement(MaterialPageRoute(builder: (_) => const HomeScreen()));
  }

  @override
  void dispose() {
    _server.dispose();
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(24),
            children: [
              Container(
                width: 56,
                height: 56,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppFarben.akzent,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(
                  Icons.format_paint_outlined,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 20),
              Text(
                'Malerrapport',
                style: tt.headlineSmall?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Text(
                'Gib deinen persönlichen Zugangscode ein. '
                'Den bekommst du vom Chef.',
                style: tt.bodyMedium?.copyWith(color: AppFarben.textLeise),
              ),
              const SizedBox(height: 28),
              if (_andererServer) ...[
                TextField(
                  controller: _server,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  decoration: const InputDecoration(labelText: 'Server'),
                ),
                const SizedBox(height: 12),
              ],
              TextField(
                controller: _code,
                autocorrect: false,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(
                  labelText: 'Zugangscode',
                  hintText: 'XXXX-XXXX-XXXX-XXXX',
                ),
                onSubmitted: (_) => _verbinden(),
              ),
              if (_fehler != null) ...[
                const SizedBox(height: 12),
                Text(
                  _fehler!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
              const SizedBox(height: 24),
              FilledButton(
                onPressed: _busy ? null : _verbinden,
                child: _busy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text('Anmelden'),
              ),
              const SizedBox(height: 8),
              if (!_andererServer)
                TextButton(
                  onPressed: () => setState(() => _andererServer = true),
                  child: const Text('Anderer Server'),
                ),
              TextButton(
                onPressed: _busy ? null : _demo,
                child: const Text('Demo ansehen (ohne Server)'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
