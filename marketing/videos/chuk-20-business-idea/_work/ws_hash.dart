// Workspace.displayColor / displayIcon index for a name (lib/models/workspace_model.dart):
// colour = name.hashCode.abs() % 12, icon = (hashCode.abs() ~/ 7) % 16. "Tax helper" must
// give 1 / 13 (episode 12's widget test). Run: dart run _work/ws_hash.dart
void main() {
  for (final n in const ['Tax helper', 'Side project']) {
    final h = n.hashCode.abs();
    print('$n hash $h color ${h % 12} icon ${(h ~/ 7) % 16}');
  }
}
