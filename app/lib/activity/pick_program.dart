import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import 'game_activity.dart';
import 'installed_games.dart';

/// Answers with the path of a program, or null if the person closed the window.
typedef PickProgram = Future<String?> Function();

Future<String?> _pick() async =>
    (await openFile(confirmButtonText: 'Choose this game'))?.path;

/// Lets the person pick any program as a game, and name it. [label] says what the name is
/// for. Null if they changed their mind.
Future<Game?> pickProgramAsGame(
  BuildContext context, {
  required String label,
  PickProgram? pickProgram,
}) async {
  final path = await (pickProgram ?? _pick)();
  if (path == null || !context.mounted) return null;
  final name = await showDialog<String>(
    context: context,
    builder: (_) => _NameDialog(path: path, label: label),
  );
  return name == null ? null : Game.program(name, path);
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.path, required this.label});

  final String path;
  final String label;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _name = TextEditingController(
    text: widget.path
        .split(RegExp(r'[/\\]'))
        .last
        .replaceFirst(RegExp(r'\.exe$', caseSensitive: false), ''),
  );

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _done() {
    if (tidyLine(_name.text) case final name?) Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('What is this game called?'),
    content: SizedBox(
      width: 360,
      child: TextField(
        controller: _name,
        autofocus: true,
        maxLength: 128,
        decoration: InputDecoration(labelText: widget.label, counterText: ''),
        onSubmitted: (_) => _done(),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _done, child: const Text('Add')),
    ],
  );
}
