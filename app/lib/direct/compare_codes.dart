import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../screens/call_code.dart';
import '../screens/call_places.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'direct_messages.dart';
import 'direct_parts.dart';

/// A press that was meant for the button before must not count as an answer.
const answerAfter = Duration(seconds: 1);

/// Compares a code with [device] of someone in [chat], as in a call.
Future<void> compareCodes(
  BuildContext context,
  Session session,
  DirectChat chat,
  DirectDevice device,
) => showCallWindow(
  context,
  _CompareCodes(session: session, chat: chat, device: device),
);

enum _Step { comparing, again, differ, done }

class _CompareCodes extends StatefulWidget {
  const _CompareCodes({
    required this.session,
    required this.chat,
    required this.device,
  });

  final Session session;
  final DirectChat chat;
  final DirectDevice device;

  @override
  State<_CompareCodes> createState() => _CompareCodesState();
}

class _CompareCodesState extends State<_CompareCodes> {
  late _Step _step;

  /// What the person sees, or saw last.
  DirectCode? _shown;
  bool _isBusy = false;
  bool _mayAnswer = false;
  Timer? _waiting;

  DirectCode? get _now => widget.chat.codeOf(widget.device);

  /// Whether it says that it is the person's own, so that they have both at hand.
  bool get _isMine => widget.device.isMine;
  String get _own => widget.device.name.isEmpty
      ? 'the other device'
      : '“${widget.device.name}”';
  String get _name =>
      _shown?.name ??
      widget.session.nameInChat(widget.chat, widget.device.userId);

  @override
  void initState() {
    super.initState();
    widget.chat.addListener(_onChange);
    _show();
  }

  @override
  void dispose() {
    _waiting?.cancel();
    widget.chat.removeListener(_onChange);
    super.dispose();
  }

  /// Puts the code of now on screen. Only the person may cause this.
  void _show() {
    _waiting?.cancel();
    _mayAnswer = false;
    final code = _now;
    if (code == null) {
      _step = _Step.again;
      return;
    }
    _shown = code;
    _step = _Step.comparing;
    _waiting = Timer(answerAfter, () => setState(() => _mayAnswer = true));
  }

  void _onChange() {
    if (!mounted || _step == _Step.done) return;
    setState(() {
      if (_step == _Step.comparing && _now != _shown) _startAgain();
    });
  }

  void _startAgain() {
    _waiting?.cancel();
    _step = _Step.again;
  }

  Future<void> _match() async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _isBusy = true);
    var isSaved = false;
    try {
      isSaved = await widget.chat.confirmCode(widget.device, _shown!);
    } on ApiException catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(error.message)));
      if (mounted) setState(() => _isBusy = false);
      return;
    }
    if (!mounted) return;
    setState(() {
      _isBusy = false;
      if (isSaved) {
        _step = _Step.done;
      } else if (_step == _Step.comparing) {
        _startAgain();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final title = 'Compare codes with ${_isMine ? _own : _name}';
    final palette = context.palette;
    return switch (_step) {
      _Step.comparing => CallWindow(
        title: title,
        close: 'Cancel',
        before: OutlinedButton(
          onPressed: _isBusy
              ? null
              : () => setState(() => _step = _Step.differ),
          child: const Text('Codes differ'),
        ),
        actions: [
          FilledButton(
            onPressed: _mayAnswer && !_isBusy ? _match : null,
            child: const Text('Codes match'),
          ),
        ],
        children: [
          _who(context),
          if (_isMine)
            MixedText([
              'Open this conversation on $_own too, and press ',
              const Strong('Compare codes'),
              ' there. Both have to show the same code, all twelve groups.',
            ])
          else
            MixedText([
              'Ask $_name to open ',
              const Strong('Details'),
              ' in this conversation, and to press the shield beside your device. '
                  'Then read the code to each other, all twelve groups.',
            ]),
          CodeBox(_shown!.code),
          if (!_isMine)
            Text(
              'Best over something other than Null9, or by voice if you know how '
              "$_name sounds. You each confirm for yourselves, because your app can't "
              'speak for $_name.',
              style: TextStyle(fontSize: 14, height: 1.5, color: palette.muted),
            ),
        ],
      ),
      _Step.again => CallWindow(
        title: title,
        close: 'Cancel',
        actions: [
          FilledButton(
            onPressed: _now == null ? null : () => setState(_show),
            child: const Text('Show the new code'),
          ),
        ],
        children: [
          _who(context),
          DirectCard(
            icon: Icons.warning_amber_rounded,
            title: 'Start again with a new code',
            text: _now == null
                ? 'There is no code right now, because the device is not in this '
                      'conversation any more.'
                : 'Something changed, so the old code no longer counts. Nothing '
                      'was saved. ${_isMine ? _capital(_own) : _name} has a new code too.',
          ),
        ],
      ),
      _Step.differ => CallWindow(
        title: 'The codes differ',
        close: 'Close',
        actions: [
          FilledButton(
            onPressed: () => setState(_show),
            child: const Text('Compare once more'),
          ),
        ],
        children: _isMine
            ? [
                MixedText([
                  Strong('${_capital(_own)} was not confirmed.'),
                  ' It could be someone else, under your name. Compare once more, or remove it from this conversation.',
                ]),
              ]
            : [
                MixedText([
                  Strong('$_name was not verified.'),
                  " Until this is cleared up, don't write anything private here.",
                ]),
                const MixedText([
                  'First compare once more. Each device has a code of its own, so one of '
                      'you may have looked at another one.',
                ]),
                MixedText([
                  'If it differs again, someone may be sitting between you and $_name. '
                      'Reach $_name some other way and tell them.',
                ]),
              ],
      ),
      _Step.done => CallWindow(
        title: title,
        actions: [
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context),
            child: const Text('Done'),
          ),
        ],
        children: [
          _who(context),
          Semantics(
            liveRegion: true,
            child: _isMine
                ? MixedText([
                    Strong('${_capital(_own)} is confirmed as yours.'),
                  ])
                : MixedText([
                    Strong("This device of $_name's is verified."),
                    ' $_name has to confirm too, for their app to know you.',
                  ]),
          ),
        ],
      ),
    };
  }

  /// With the letter only: anyone can copy a picture.
  Widget _who(BuildContext context) => Row(
    spacing: 12,
    children: [
      Avatar(id: widget.device.userId, name: _name),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _name,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            if (_shown case final shown? when !_isMine)
              Text(
                'Username ${shown.username}',
                style: TextStyle(fontSize: 14, color: context.palette.muted),
              ),
          ],
        ),
      ),
    ],
  );
}

String _capital(String text) => text[0].toUpperCase() + text.substring(1);

/// A code to compare, on a ground of its own.
class CodeBox extends StatelessWidget {
  const CodeBox(this.code, {super.key});

  final String code;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: context.palette.code,
      borderRadius: context.palette.corners,
    ),
    child: CodeText(code, readsGroups: true),
  );
}
