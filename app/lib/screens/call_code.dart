import 'package:material_ui/material_ui.dart';

import '../state/code_checks.dart';
import '../theme/palette.dart';
import 'parts.dart';

/// Shows the call code, to compare it with the others.
Future<void> showCallCode(BuildContext context, CodeChecks checks) =>
    showDialog<void>(
      context: context,
      builder: (_) => _CodeDialog(checks: checks),
    );

/// Says with how many devices the code was compared, and opens it. This says
/// nothing about encryption, which has a sign of its own.
class CodeSign extends StatelessWidget {
  const CodeSign({super.key, required this.checks});

  final CodeChecks checks;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return ListenableBuilder(
      listenable: checks,
      builder: (context, _) {
        final all = checks.others.length;
        final done = checks.comparedCount;
        final isDone = done == all;
        final colour = isDone ? palette.listText : palette.listAccent;
        final style = TextStyle(fontSize: 14, color: colour);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (checks.code != null && all > 0)
              Semantics(
                button: true,
                child: InkWell(
                  borderRadius: palette.corners,
                  onTap: () => showCallCode(context, checks),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight:
                          Theme.of(context).platform == TargetPlatform.android
                          ? 48
                          : 28,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 6,
                      children: [
                        Icon(
                          isDone
                              ? Icons.verified_user_outlined
                              : Icons.warning_amber_rounded,
                          size: 16,
                          color: colour,
                        ),
                        Flexible(
                          child: Text(
                            isDone
                                ? 'Code compared'
                                : done == 0
                                ? 'Code not compared'
                                : 'Compared with $done of $all devices',
                            style: style,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (checks.news case final news?)
              Semantics(
                liveRegion: true,
                child: Text(
                  news,
                  style: TextStyle(fontSize: 14, color: palette.listText),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Warns about people who came with another device than before.
class NewDeviceNote extends StatelessWidget {
  const NewDeviceNote({super.key, required this.checks});

  final CodeChecks checks;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: checks,
    builder: (context, _) {
      final names = {
        for (final person in checks.warnings) checks.personName(person),
      };
      if (names.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.fromLTRB(28, 12, 28, 0),
        child: Note(
          text: names.length == 1
              ? '${names.single} joined on a new device. Compare the call code '
                    'to be sure it is ${names.single}.'
              : '${names.join(', ')} joined on new devices. Compare the call '
                    'code to be sure it is them.',
          action: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton(
                onPressed: () => showCallCode(context, checks),
                child: const Text('Show code'),
              ),
              IconButton(
                tooltip: 'Dismiss',
                onPressed: checks.dismissWarnings,
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _CodeDialog extends StatefulWidget {
  const _CodeDialog({required this.checks});

  final CodeChecks checks;

  @override
  State<_CodeDialog> createState() => _CodeDialogState();
}

class _CodeDialogState extends State<_CodeDialog> {
  late final int _arrivalsBefore;

  CodeChecks get _checks => widget.checks;

  @override
  void initState() {
    super.initState();
    _arrivalsBefore = _checks.arrivals;
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Compare the call code'),
    scrollable: true,
    content: SizedBox(
      width: 400,
      child: ListenableBuilder(
        listenable: _checks,
        builder: (context, _) => switch (_checks.code) {
          final code? => _comparison(context, code),
          null => const Text(
            'There is no code now, because there are no keys.',
          ),
        },
      ),
    ),
    actions: [
      FilledButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Done'),
      ),
    ],
  );

  Widget _comparison(BuildContext context, String code) {
    final palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        const Text(
          'If someone sees the same code, you two are in the same call and see '
          'the same list of people. Tick each device you have checked.',
        ),
        if (_checks.arrivals != _arrivalsBefore)
          const Note(
            text: 'Someone joined, so the code changed. Compare it again.',
          ),
        Semantics(
          // Read digit by digit, as people say it to each other.
          label: 'Call code: ${code.replaceAll(' ', ', ').split('').join(' ')}',
          excludeSemantics: true,
          child: Column(
            spacing: 6,
            children: [
              for (final row in _rows(code))
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  spacing: 12,
                  children: [
                    for (final group in row)
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            group,
                            style: TextStyle(
                              fontFamily: Palette.codeFont,
                              fontSize: 26,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
        Column(
          children: [
            for (final person in _checks.others)
              CheckboxListTile(
                key: ValueKey((person.id, person.deviceKey)),
                contentPadding: EdgeInsets.zero,
                secondary: Avatar(
                  id: person.userId,
                  name: person.name,
                  size: 30,
                ),
                title: Text(_checks.nameOf(person)),
                subtitle: Text(
                  [
                    _checks.isCompared(person) ? 'Compared' : 'Not compared',
                    if (_checks.isNew(person)) 'New device',
                    if (!person.isConnected) 'Can listen, but is not connected',
                  ].join('. '),
                ),
                value: _checks.isCompared(person),
                onChanged: (matches) =>
                    _checks.mark(person, seen: code, matches: matches!),
              ),
          ],
        ),
        for (final (name, count) in _checks.withSeveral)
          Text(
            '$name is here on $count devices. Ask $name whether they are all '
            'theirs.',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        Text(
          'Comparing outside Null9 is safer than reading it aloud. The code '
          'changes when someone joins or leaves, and about once an hour. Any '
          'device that joins clears your ticks.',
          style: TextStyle(fontSize: 14, color: palette.muted),
        ),
      ],
    );
  }
}

/// Two rows of three groups.
List<List<String>> _rows(String code) {
  final groups = code.split(' ');
  return [groups.take(3).toList(), groups.skip(3).toList()];
}
