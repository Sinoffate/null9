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
        CodeText(code),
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
                    ?_checks.guestSignOf(person.userId)?.text,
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

/// A code to compare, in rows of three groups.
class CodeText extends StatelessWidget {
  const CodeText(this.code, {super.key, this.readsGroups = false});

  final String code;

  /// Whether a screen reader stops at each group, because the whole is too long.
  final bool readsGroups;

  /// Digit by digit, as people say it to each other.
  static String _digits(String text) => text.split('').join(' ');

  @override
  Widget build(BuildContext context) {
    final groups = code.split(' ');
    Widget show(String group) => FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        group,
        semanticsLabel: _digits(group),
        style: const TextStyle(
          fontFamily: Palette.codeFont,
          fontSize: 26,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
    final rows = Column(
      spacing: 6,
      children: [
        for (var start = 0; start < groups.length; start += 3)
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            spacing: 12,
            children: [
              for (final group in groups.skip(start).take(3))
                Flexible(
                  child: readsGroups
                      ? Semantics(container: true, child: show(group))
                      : show(group),
                ),
            ],
          ),
      ],
    );
    return readsGroups
        ? rows
        : Semantics(
            label: 'Call code: ${groups.map(_digits).join(' , ')}',
            excludeSemantics: true,
            child: rows,
          );
  }
}
