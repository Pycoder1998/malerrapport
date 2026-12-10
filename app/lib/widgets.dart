import 'package:material_ui/material_ui.dart';

import 'main.dart' show AppFarben;

/// Beschriftung über einem Eingabefeld (statt im Feld drin) –
/// so bleibt sie auch bei schmalen Feldern und mit Inhalt immer lesbar.
class MitLabel extends StatelessWidget {
  final String label;
  final Widget child;
  const MitLabel(this.label, this.child, {super.key});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 5),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: AppFarben.textLeise,
            ),
          ),
        ),
        child,
      ],
    );
  }
}
