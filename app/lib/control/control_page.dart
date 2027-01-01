import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../permissions/timeouts.dart';
import '../screens/parts.dart';
import '../theme/palette.dart';
import 'commands.dart';
import 'programs.dart';

/// The page of the settings about what can control Null9 from elsewhere.
class ControlPage extends StatelessWidget {
  const ControlPage({super.key});

  @override
  Widget build(BuildContext context) {
    final programs = ProgramsScope.of(context);
    if (programs == null) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 756),
        child: Material(
          type: MaterialType.transparency,
          child: ListView(
            padding: context.palette.page(top: 12),
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const PageHeading('Programs on this computer', size: 18),
                subtitle: _Muted(
                  'Your own scripts and button boxes can press a few buttons of '
                  'Null9.${programs.isOn ? ' They see whether you are in a call and '
                            'muted, and no names, channels or messages.' : ''}',
                ),
                value: programs.isOn,
                onChanged: (isOn) => programs.isOn = isOn,
              ),
              if (programs.isOn) ..._list(context, programs),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _list(BuildContext context, Programs programs) => [
    const SizedBox(height: 12),
    const _Warning(),
    const SizedBox(height: 16),
    if (programs.state == DoorState.failed)
      const Padding(
        padding: EdgeInsets.only(bottom: 16),
        child: Note(
          title: 'Programs do not reach Null9 now.',
          text: 'Perhaps it runs twice. It tries again every 30 seconds.',
        ),
      )
    else if (programs.state == DoorState.missing)
      const Padding(
        padding: EdgeInsets.only(bottom: 16),
        child: Note(
          title: 'Programs can not reach Null9 on this computer.',
          text:
              'The system gives you no folder that only you can open. It would '
              'be named in XDG_RUNTIME_DIR.',
        ),
      ),
    for (final (at, program) in programs.all.indexed)
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: _ProgramCard(
          key: ValueKey(program.id),
          programs: programs,
          program: program,
          onRemove: () => _remove(context, programs, program, at),
        ),
      ),
    const SizedBox(height: 6),
    Wrap(
      spacing: 12,
      runSpacing: 8,
      children: [
        OutlinedButton.icon(
          onPressed: programs.all.length < Programs.most
              ? () => unawaited(_add(context, programs))
              : null,
          icon: const Icon(Icons.add),
          label: const Text('Add a program'),
        ),
        OutlinedButton.icon(
          onPressed: () => unawaited(
            showDialog<void>(
              context: context,
              builder: (_) => const _Commands(),
            ),
          ),
          icon: const Icon(Icons.terminal),
          label: const Text('The commands'),
        ),
      ],
    ),
  ];

  static Future<void> _add(BuildContext context, Programs programs) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => const _AddProgram(),
    );
    if (name == null || !context.mounted) return;
    final (:program, :key) = programs.add(name);
    await _showKey(context, program, key);
  }

  static void _remove(
    BuildContext context,
    Programs programs,
    ControlProgram program,
    int at,
  ) {
    programs.remove(program);
    ScaffoldMessenger.of(context)
      // An older "Undo" would take back something else.
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 10),
          persist: false,
          content: Text("${program.name} can't control Null9 any more"),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () => programs.bringBack(program, at: at),
          ),
        ),
      );
  }
}

Future<void> _showKey(
  BuildContext context,
  ControlProgram program,
  String key,
) => showDialog<void>(
  context: context,
  // A click beside it would lose the key.
  barrierDismissible: false,
  builder: (_) => _KeyWindow(name: program.name, programKey: key),
);

class _Muted extends StatelessWidget {
  const _Muted(this.text);

  final String text;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: TextStyle(fontSize: 14, color: context.palette.muted));
}

/// Always there, because a list with switches looks like protection.
class _Warning extends StatelessWidget {
  const _Warning();

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: context.palette.panel,
        borderRadius: context.palette.corners,
      ),
      child: const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Icon(Icons.warning_amber_rounded),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'This does not protect you from a bad program',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                _Muted(
                  'A bad program on your computer can press keys and use Null9 '
                  'as you do, with or without this list. The list shows you '
                  'what each program did, and lets you take one out.',
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _ProgramCard extends StatefulWidget {
  const _ProgramCard({
    super.key,
    required this.programs,
    required this.program,
    required this.onRemove,
  });

  final Programs programs;
  final ControlProgram program;
  final VoidCallback onRemove;

  @override
  State<_ProgramCard> createState() => _ProgramCardState();
}

class _ProgramCardState extends State<_ProgramCard> {
  bool _isOpen = false;

  /// "today at 14:20", to go after other words.
  static String _when(BuildContext context, DateTime at) {
    final text = momentText(context, at);
    final end = text.indexOf(' ');
    return switch (text.substring(0, end)) {
      final day && ('Today' || 'Yesterday' || 'Tomorrow') =>
        '${day.toLowerCase()} at${text.substring(end)}',
      _ => 'on $text',
    };
  }

  String _about(BuildContext context) {
    final ControlProgram(:last, :stoppedAt) = widget.program;
    if (stoppedAt != null) {
      return 'Stopped ${_when(context, stoppedAt)}, because it sent too much';
    }
    if (last == null) return 'It has done nothing yet';
    final when = _when(context, last.at);
    return last.isRefusal
        ? 'Refused $when: ${last.text}'
        : '${last.text[0].toUpperCase()}${last.text.substring(1)} $when';
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final _ProgramCard(:programs, :program, :onRemove) = widget;
    final isStopped = program.stoppedAt != null;
    final edge = BorderSide(color: palette.line);
    return Container(
      decoration: BoxDecoration(
        border: Border.fromBorderSide(edge),
        borderRadius: palette.corners,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              spacing: 8,
              children: [
                Icon(
                  isStopped ? Icons.warning_amber_rounded : Icons.terminal,
                  color: isStopped ? palette.warning : null,
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        program.name,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      _Muted(_about(context)),
                    ],
                  ),
                ),
                if (isStopped)
                  OutlinedButton(
                    onPressed: () => programs.forgive(program),
                    child: Text(
                      'Let it go on',
                      semanticsLabel: 'Let ${program.name} go on',
                    ),
                  ),
                IconButton(
                  tooltip: _isOpen
                      ? 'Hide what ${program.name} may do'
                      : 'What ${program.name} may do',
                  onPressed: () => setState(() => _isOpen = !_isOpen),
                  icon: Icon(_isOpen ? Icons.expand_less : Icons.expand_more),
                ),
                IconButton(
                  tooltip: 'Take out ${program.name}',
                  onPressed: onRemove,
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
          ),
          if (_isOpen) ...[
            for (final permit in Permit.values)
              DecoratedBox(
                decoration: BoxDecoration(border: Border(top: edge)),
                child: SwitchListTile(
                  contentPadding: const EdgeInsets.only(left: 56, right: 16),
                  dense: true,
                  title: Text(
                    permit.title,
                    style: const TextStyle(fontSize: 16),
                  ),
                  subtitle: switch (permit.warning) {
                    final warning? => _Muted(warning),
                    null => null,
                  },
                  value: program.permits.contains(permit),
                  onChanged: (isGiven) =>
                      programs.setPermit(program, permit, isGiven: isGiven),
                ),
              ),
            Container(
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.fromLTRB(44, 4, 16, 4),
              decoration: BoxDecoration(border: Border(top: edge)),
              child: TextButton(
                onPressed: () => unawaited(
                  showDialog<void>(
                    context: context,
                    builder: (_) => _NewKey(
                      name: program.name,
                      onPressed: () => unawaited(
                        _showKey(context, program, programs.renewKey(program)),
                      ),
                    ),
                  ),
                ),
                child: const Text('Make a new key'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _AddProgram extends StatefulWidget {
  const _AddProgram();

  @override
  State<_AddProgram> createState() => _AddProgramState();
}

class _AddProgramState extends State<_AddProgram> {
  final _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _done() {
    final name = _name.text.trim();
    if (name.isNotEmpty) Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Add a program'),
    scrollable: true,
    content: SizedBox(
      width: 400,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          LabelledField(
            label: 'What do you want to call it?',
            controller: _name,
            autofocus: true,
            longest: Programs.longestName,
            onChanged: (_) => setState(() {}),
            onSubmitted: _done,
          ),
          const _Muted(
            'It may mute, deafen, leave and join muted. You can change that '
            'afterwards.',
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _name.text.trim().isEmpty ? null : _done,
        child: const Text('Add it'),
      ),
    ],
  );
}

class _NewKey extends StatelessWidget {
  const _NewKey({required this.name, required this.onPressed});

  final String name;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Make a new key for $name?'),
    content: const Text('The old one stops working at once.'),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          Navigator.pop(context);
          onPressed();
        },
        child: const Text('Make a new key'),
      ),
    ],
  );
}

class _KeyWindow extends StatefulWidget {
  const _KeyWindow({required this.name, required this.programKey});

  final String name;
  final String programKey;

  @override
  State<_KeyWindow> createState() => _KeyWindowState();
}

class _KeyWindowState extends State<_KeyWindow> {
  bool _isCopied = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.programKey));
    if (mounted) setState(() => _isCopied = true);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AlertDialog(
      title: Text('The key of ${widget.name}'),
      scrollable: true,
      content: SizedBox(
        width: 480,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            const _Muted(
              'Put it into the program, so that Null9 knows who is asking. '
              'For the command null9, save it in a file that only you can open.',
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
              decoration: BoxDecoration(
                color: palette.code,
                border: Border.all(color: palette.line),
                borderRadius: palette.corners,
              ),
              child: Row(
                spacing: 12,
                children: [
                  Expanded(
                    child: SelectableText(
                      widget.programKey,
                      style: const TextStyle(fontFamily: Palette.codeFont),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => unawaited(_copy()),
                    icon: Icon(_isCopied ? Icons.check : Icons.copy_outlined),
                    label: Text(_isCopied ? 'Copied' : 'Copy'),
                  ),
                ],
              ),
            ),
            const _Muted(
              "You can't see it again later, but you can make a new one.",
            ),
          ],
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Done'),
        ),
      ],
    );
  }
}

/// What to type. The installer on Windows puts no program where a console looks for it, so
/// the whole path stands here.
class _Commands extends StatelessWidget {
  const _Commands();

  static final _first = [
    for (final command in Command.values)
      if (command.permit?.startsOn ?? true) command,
  ];
  static final _others = [
    for (final command in Command.values)
      if (!_first.contains(command)) command,
  ];

  static const _guide =
      'https://github.com/Sinoffate/null9/blob/main/docs/control-from-programs.md';

  @override
  Widget build(BuildContext context) {
    const code = TextStyle(fontFamily: Palette.codeFont, fontSize: 15);
    TableRow row(String typed, String about) => TableRow(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(0, 4, 16, 4),
          child: Text('null9 $typed', style: code),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: _Muted(about),
        ),
      ],
    );
    Widget table(List<Command> commands) => Table(
      columnWidths: const {0: IntrinsicColumnWidth(), 1: FlexColumnWidth()},
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      children: [
        for (final command in commands)
          if (command == Command.sound) ...[
            row('sound "Drum roll"', command.title),
            row('sound stop', 'Stop it'),
          ] else
            row(
              '${command.word}${command.hasName ? ' "Workshop"' : ''}',
              command.title,
            ),
      ],
    );
    return AlertDialog(
      title: const Text('The commands'),
      scrollable: true,
      content: SizedBox(
        width: 560,
        child: SelectionArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              table(_first),
              const _Muted('Only if you allowed it for the program'),
              table(_others),
              const SizedBox(height: 4),
              const _Muted('Each needs the key of the program, in a file:'),
              const Text('null9 --key-file FILE mute', style: code),
              const _Muted('The whole path of null9 on this computer:'),
              Text(Platform.resolvedExecutable, style: code),
              const _Muted('More, with examples: $_guide'),
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Done'),
        ),
      ],
    );
  }
}
