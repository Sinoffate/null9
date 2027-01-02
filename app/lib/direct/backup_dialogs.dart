import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart' show PlatformException;
import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../keep_light/waiting.dart';
import '../permissions/parts.dart' show problemText;
import '../screens/message_tile.dart' show timeOf;
import '../screens/parts.dart';
import '../state/session.dart';
import '../streamer_mode/covered.dart';
import '../theme/palette.dart';
import 'direct_messages.dart';
import 'direct_parts.dart';
import 'secret_clipboard.dart';

const _text = TextStyle(fontSize: 16, height: 1.5);

/// Such as "today at 19:20" or "12 December, 18:53".
String backupTime(BuildContext context, DateTime time) {
  final now = DateTime.now();
  final clock = timeOf(context, time);
  return DateUtils.isSameDay(time, now)
      ? 'today at $clock'
      : '${dayInWords(time, withYear: time.year != now.year)}, $clock';
}

/// Turns the locked backup on, or makes a new code for it: what it costs, the code, and
/// one group of it typed again.
Future<void> showTurnOnBackup(
  BuildContext context,
  Session session,
  DirectMessages direct,
) => showDialog<void>(
  context: context,
  builder: (_) => _TurnOn(
    session: session,
    direct: direct,
    isNewCode: direct.backup.state != DirectBackupState.off,
  ),
);

enum _Step { cost, code, check }

class _TurnOn extends StatefulWidget {
  const _TurnOn({
    required this.session,
    required this.direct,
    required this.isNewCode,
  });

  final Session session;
  final DirectMessages direct;

  /// Whether there is a backup already, which another code opens.
  final bool isNewCode;

  @override
  State<_TurnOn> createState() => _TurnOnState();
}

class _TurnOnState extends State<_TurnOn> {
  static const _places = [
    'first',
    'second',
    'third',
    'fourth',
    'fifth',
    'sixth',
    'seventh',
    'eighth',
  ];

  final _typed = TextEditingController();
  final int _place = Random().nextInt(_places.length);
  NewBackupCode? _code;
  var _step = _Step.cost;
  bool _isCopied = false;
  Future<void>? _turningOn;
  String? _problem;

  @override
  void dispose() {
    _typed.dispose();
    final code = _code;
    // It is still in use if the window was closed early.
    if (code != null) {
      unawaited((_turningOn ?? Future.value()).whenComplete(code.dispose));
    }
    super.dispose();
  }

  void _go(_Step step) => setState(() {
    _step = step;
    _problem = null;
    _isCopied = false;
    if (step == _Step.code) _code ??= widget.direct.makeBackupCode();
  });

  Future<void> _copy() async {
    var isCopied = true;
    try {
      await copySecret(_code!.text);
    } on PlatformException {
      isCopied = false;
    }
    if (!mounted || _step != _Step.code) return;
    setState(() {
      _isCopied = isCopied;
      _problem = isCopied
          ? null
          : 'Null9 could not copy it. Try again, or write it down.';
    });
  }

  Future<void> _turnOn() async {
    final code = _code!;
    if (!code.isGroup(_place, _typed.text)) {
      return setState(
        () => _problem =
            'That is not the ${_places[_place]} group. Look at what you wrote '
            'down once more.',
      );
    }
    final messenger = ScaffoldMessenger.of(context);
    final work = widget.direct.turnOnBackup(code);
    setState(() {
      _problem = null;
      // Whoever asks for the result is below.
      _turningOn = work.then((_) {}, onError: (_) {});
    });
    try {
      await work;
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Your backup is on. Null9 uploads it now.'),
        ),
      );
      if (mounted) Navigator.pop(context);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _turningOn = null;
        _problem = problemText(widget.session, error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final (title, parts, actions) = switch (_step) {
      _Step.cost => _cost(context),
      _Step.code => _showCode(context),
      _Step.check => _check(context),
    };
    return AlertDialog(
      key: ValueKey(_step),
      scrollable: true,
      title: Text(title),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            ...parts,
            if (_problem case final problem?) Problem(problem),
          ],
        ),
      ),
      actionsOverflowButtonSpacing: 8,
      actions: actions,
    );
  }

  (String, List<Widget>, List<Widget>) _cost(BuildContext context) => (
    widget.isNewCode ? 'Make a new backup code?' : 'Keep a locked backup?',
    [
      if (widget.isNewCode)
        const Text(
          'Null9 makes a new backup from what is on this device. Once it is '
          'complete, the old one is deleted and its code opens nothing.',
          style: _text,
        ),
      const Text(
        'The server keeps a sealed copy of your messages. Only a code that you get '
        'now opens it. Nobody can replace a lost code, not even whoever runs the '
        'server.',
        style: _text,
      ),
      const _Point(
        Icons.info_outline,
        'Whoever gets the code and the copy can read everything in it.',
      ),
      const _Point(
        Icons.people_outline,
        "It holds what others wrote to you too. They aren't told.",
      ),
    ],
    [
      OutlinedButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Not now'),
      ),
      FilledButton(
        onPressed: () => _go(_Step.code),
        child: const Text('Show my backup code'),
      ),
    ],
  );

  (String, List<Widget>, List<Widget>) _showCode(BuildContext context) => (
    'Your backup code',
    [
      const Text(
        'Write it down or keep it in a password manager. You see it only this '
        'once.',
        style: _text,
      ),
      Covered(what: 'Your backup code', child: _CodeGroups(_code!.text)),
      Center(
        child: Semantics(
          liveRegion: _isCopied,
          child: OutlinedButton.icon(
            icon: Icon(_isCopied ? Icons.check : Icons.copy_outlined),
            onPressed: () => unawaited(_copy()),
            label: Text(_isCopied ? 'Copied' : 'Copy'),
          ),
        ),
      ),
    ],
    [
      OutlinedButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => _go(_Step.check),
        child: const Text('I have it'),
      ),
    ],
  );

  (String, List<Widget>, List<Widget>) _check(BuildContext context) {
    final place = _places[_place];
    final isBusy = _turningOn != null;
    return (
      'Do you have it?',
      [
        Text(
          'Look at what you wrote down, and type the $place group.',
          style: _text,
        ),
        _CodeField(
          controller: _typed,
          label: '${place[0].toUpperCase()}${place.substring(1)} group',
          onDone: isBusy ? null : _turnOn,
        ),
      ],
      [
        OutlinedButton(
          onPressed: isBusy ? null : () => _go(_Step.code),
          child: const Text('Show it again'),
        ),
        FilledButton(
          onPressed: isBusy ? null : _turnOn,
          child: Text(
            widget.isNewCode ? 'Use the new code' : 'Turn on the backup',
          ),
        ),
      ],
    );
  }
}

class _Point extends StatelessWidget {
  const _Point(this.icon, this.text);

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 12,
    children: [
      Icon(icon, size: 20),
      Expanded(child: Text(text, style: const TextStyle(fontSize: 16))),
    ],
  );
}

/// The eight groups. A screen reader stops at each, and reads it letter by letter.
class _CodeGroups extends StatelessWidget {
  const _CodeGroups(this.code);

  final String code;

  @override
  Widget build(BuildContext context) {
    final groups = code.split('-');
    // Two beside each other on a phone, or with large letters.
    final isNarrow = MediaQuery.sizeOf(context).width < phoneWidth;
    final inRow = isNarrow || hasLargeText(context) ? 2 : 4;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: context.palette.code,
        borderRadius: context.palette.corners,
      ),
      child: Column(
        spacing: 10,
        children: [
          for (var start = 0; start < groups.length; start += inRow)
            Row(
              children: [
                for (final group in groups.skip(start).take(inRow))
                  Expanded(
                    child: Semantics(
                      container: true,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          group,
                          semanticsLabel: group.split('').join(' '),
                          style: const TextStyle(
                            fontFamily: Palette.codeFont,
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _CodeField extends StatelessWidget {
  const _CodeField({
    required this.controller,
    required this.label,
    required this.onDone,
  });

  final TextEditingController controller;
  final String label;

  /// Null while it is being checked.
  final Future<void> Function()? onDone;

  @override
  Widget build(BuildContext context) => Covered(
    what: label,
    child: LabelledField(
      label: label,
      controller: controller,
      isCode: true,
      autofocus: true,
      isEnabled: onDone != null,
      onSubmitted: () => unawaited(onDone?.call()),
    ),
  );
}

/// Brings messages back from the backup. Without [hasKey], it asks for the code.
Future<void> showRestoreBackup(
  BuildContext context,
  Session session,
  DirectMessages direct, {
  bool hasKey = false,
}) async {
  // The card that led here goes away once the messages are back.
  final navigator = Navigator.of(context, rootNavigator: true);
  final next = await showDialog<_Next>(
    context: context,
    builder: (_) => _Restore(session: session, direct: direct, hasKey: hasKey),
  );
  if (next == null || !navigator.mounted) return;
  await switch (next) {
    _Next.delete => showDeleteBackup(navigator.context, session, direct),
    _Next.newCode => showTurnOnBackup(navigator.context, session, direct),
  };
}

enum _Next { delete, newCode }

class _Restore extends StatefulWidget {
  const _Restore({
    required this.session,
    required this.direct,
    required this.hasKey,
  });

  final Session session;
  final DirectMessages direct;
  final bool hasKey;

  @override
  State<_Restore> createState() => _RestoreState();
}

class _RestoreState extends State<_Restore> {
  final _typed = TextEditingController();
  bool _isBusy = false;
  String? _problem;
  DirectRestored? _done;

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      final done = await widget.direct.restoreBackup(
        typed: widget.hasKey ? null : _typed.text,
      );
      if (mounted) setState(() => _done = done);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _problem = problemText(widget.session, error));
    }
    if (mounted) setState(() => _isBusy = false);
  }

  String _result(BuildContext context, DirectRestored done) => switch (done) {
    DirectRestored(newest: null) => 'There were no messages in the backup.',
    DirectRestored(:final newest?) => [
      'Your messages are back up to ${backupTime(context, newest)}.',
      'If you wrote with someone after that, those messages were not in the '
          'backup.',
    ].join(' '),
  };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.direct,
    builder: (context, _) {
      final done = _done;
      final backup = widget.direct.backup;
      final muted = _text.copyWith(color: context.palette.muted);
      final from = switch (backup.updatedAt) {
        final time? => 'There is a backup from ${backupTime(context, time)}.',
        null => 'There is a backup.',
      };
      return AlertDialog(
        scrollable: true,
        title: const Text('Bring back your messages'),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              if (done != null) ...[
                Semantics(
                  liveRegion: true,
                  child: Text(_result(context, done), style: _text),
                ),
                if (!widget.hasKey)
                  const Text(
                    'A device that you lost may still have the key of this '
                    'backup. So nothing is added to it until you make a new '
                    'code.',
                    style: _text,
                  ),
              ] else ...[
                Text(
                  widget.hasKey
                      ? '$from This device adds what it does not have.'
                      : '$from Enter its code, or delete it for good.',
                  style: _text,
                ),
                if (!widget.hasKey)
                  _CodeField(
                    controller: _typed,
                    label: 'Backup code',
                    onDone: _isBusy ? null : _open,
                  ),
                if (_isBusy)
                  WaitingBar(
                    value: backup.part,
                    semanticsLabel: 'Bringing back your messages',
                    semanticsValue: switch (backup.part) {
                      final part? => '${(part * 100).floor()}%',
                      null => null,
                    },
                  ),
                if (!widget.hasKey)
                  Text(
                    'People you write with still see that no device of yours '
                    'confirmed this one.',
                    style: muted,
                  ),
              ],
              if (_problem case final problem?) Problem(problem),
            ],
          ),
        ),
        actionsOverflowButtonSpacing: 8,
        actions: [
          if (done == null) ...[
            OutlinedButton(
              onPressed: () => Navigator.pop(context),
              child: Text(_isBusy ? 'Close' : 'Cancel'),
            ),
            if (!widget.hasKey)
              OutlinedButton(
                onPressed: _isBusy
                    ? null
                    : () => Navigator.pop(context, _Next.delete),
                child: const Text('Delete the backup'),
              ),
            FilledButton(
              onPressed: _isBusy ? null : () => unawaited(_open()),
              child: Text(widget.hasKey ? 'Bring them back' : 'Open it'),
            ),
          ] else if (widget.hasKey)
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            )
          else ...[
            OutlinedButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Later'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, _Next.newCode),
              child: const Text('Make a new code'),
            ),
          ],
        ],
      );
    },
  );
}

Future<void> showDeleteBackup(
  BuildContext context,
  Session session,
  DirectMessages direct,
) => askThenDo(
  context,
  session,
  title: 'Delete the backup?',
  action: 'Delete it for good',
  onAction: direct.deleteBackup,
  children: const [
    Text(
      'Nobody can bring it back, not even whoever runs the server. Your messages '
      'stay on your devices. If you lose them all, the messages are gone.',
      style: _text,
    ),
  ],
);
