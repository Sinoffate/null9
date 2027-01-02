import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../guests/guest_mark.dart';
import '../state/code_checks.dart';
import '../state/known_devices.dart';
import '../state/session.dart';
import '../big_screen/pick.dart';
import '../theme/palette.dart';
import 'call_code.dart';
import 'call_places.dart';
import 'parts.dart';

/// Compares a code with [person], so that the app knows their device in later calls.
Future<void> showVerify(
  BuildContext context,
  CallPerson person, {
  bool replaces = false,
}) => showCallWindow(
  context,
  _VerifyPerson(person: person, session: CallPlaces.of(context).session),
  replaces: replaces,
);

enum _Step {
  comparing,

  /// Something that was on screen changed. The person has to ask for the new code.
  again,
  differ,
  done,
  gone,
}

class _VerifyPerson extends StatefulWidget {
  const _VerifyPerson({required this.person, required this.session});

  final CallPerson person;
  final Session session;

  @override
  State<_VerifyPerson> createState() => _VerifyPersonState();
}

class _VerifyPersonState extends State<_VerifyPerson> {
  /// A press that was meant for the button before must not count as an answer.
  static const _pause = Duration(seconds: 1);

  late _Step _step;

  /// What the person sees, or saw last.
  late PersonCheck? _shown;
  late String _name = widget.person.name;

  /// Which devices were here when [_shown] came on screen.
  Set<(String, String?)> _here = const {};
  String _reason = '';
  bool _isBusy = false;
  bool _mayAnswer = false;
  Timer? _waiting;

  CodeChecks get _checks => widget.session.codeChecks;

  CallPerson? get _person =>
      _checks.others.where((one) => one.id == widget.person.id).firstOrNull;

  @override
  void initState() {
    super.initState();
    _checks.addListener(_onChange);
    // A name can change without the call.
    widget.session.addListener(_onChange);
    _show();
  }

  @override
  void dispose() {
    _waiting?.cancel();
    _checks.removeListener(_onChange);
    widget.session.removeListener(_onChange);
    super.dispose();
  }

  Set<(String, String?)> get _devices => {
    for (final one in _checks.others) (one.id, one.deviceKey),
  };

  /// Puts the code of now on screen. Only the person may cause this.
  void _show() {
    final person = _person;
    final check = _shown = person == null ? null : _checks.checkOf(person);
    _here = _devices;
    _waiting?.cancel();
    _mayAnswer = false;
    if (person == null) {
      _step = _Step.gone;
    } else if (check == null) {
      _step = _Step.again;
      _reason = 'There is no code right now';
    } else {
      _name = check.name;
      _step = _Step.comparing;
      _waiting = Timer(_pause, () => setState(() => _mayAnswer = true));
    }
  }

  void _onChange() {
    if (!mounted || _step == _Step.done || _step == _Step.gone) return;
    setState(() {
      final person = _person;
      if (person == null) {
        _step = _Step.gone;
      } else if (_step == _Step.comparing &&
          _checks.checkOf(person) != _shown) {
        _startAgain(_whatChanged(person));
      }
    });
  }

  void _startAgain(String reason) {
    _waiting?.cancel();
    _step = _Step.again;
    _reason = reason;
  }

  String _whatChanged(CallPerson person) {
    final shown = _shown!;
    if (person.deviceKey != shown.deviceKey) return 'Something changed';
    if (person.name != shown.name) {
      return 'The server now calls this person ${person.name}';
    }
    final username = _checks.usernameOf(person.userId);
    if (username != null && username != shown.username) {
      return 'The server now gives this person the username $username';
    }
    final now = _devices;
    final joined = now.difference(_here).isNotEmpty;
    final left = _here.difference(now).isNotEmpty;
    if (joined && left) return 'Someone joined and someone left';
    if (joined) return 'Someone joined';
    if (left) return 'Someone left';
    // The hourly change looks the same as keys that started again.
    return 'Something changed';
  }

  Future<void> _match() async {
    setState(() => _isBusy = true);
    final isSaved = await _checks.confirm(_shown!);
    if (!mounted) return;
    setState(() {
      _isBusy = false;
      if (isSaved) {
        _step = _Step.done;
      } else if (_step == _Step.comparing) {
        _startAgain('Something changed');
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final title = 'Compare codes with $_name';
    final person = _person;
    return switch (_step) {
      _Step.comparing when !_shown!.canRemember => CallWindow(
        title: title,
        close: 'Close',
        children: [
          ..._comparison(context, _shown!),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              Icon(Icons.info_outline, color: context.palette.muted),
              Expanded(
                child: Text(
                  widget.session.isGuest
                      ? "Null9 can't remember anyone here. Your key ends with "
                            'your pass.'
                      : "Null9 can't remember a guest. Their key ends with the "
                            'pass.',
                  style: TextStyle(fontSize: 14, color: context.palette.muted),
                ),
              ),
            ],
          ),
        ],
      ),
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
        children: _comparison(context, _shown!),
      ),
      _Step.again => CallWindow(
        title: title,
        close: 'Cancel',
        actions: [
          FilledButton(
            onPressed: person != null && _checks.checkOf(person) != null
                ? () => setState(_show)
                : null,
            child: const Text('Show the new code'),
          ),
        ],
        children: [
          _who(context),
          Semantics(
            container: true,
            liveRegion: true,
            child: Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                border: Border.all(color: context.palette.warning),
                borderRadius: context.palette.corners,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [
                  const Text(
                    'Start again with a new code',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  MixedText([
                    '$_reason, so the old code no longer counts. Nothing was '
                        'saved. $_name has a new code too.',
                  ]),
                  if (person == null || _checks.checkOf(person) == null)
                    const MixedText(['Not possible right now.']),
                ],
              ),
            ),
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
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              Icon(Icons.warning_amber_rounded, color: context.palette.danger),
              Expanded(
                child: MixedText([
                  Strong('$_name was not verified.'),
                  " Until this is cleared up, don't say anything private in this "
                      'call.',
                ]),
              ),
            ],
          ),
          const MixedText([
            'First compare once more. The code changes when someone joins or '
                'leaves, so one of you may have read an old one.',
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
            child: MixedText([
              Strong("This device of $_name's is verified."),
              ' $_name has to confirm too, for their app to know you.',
            ]),
          ),
          if (_checks.knownProblem case final problem?
              when problem != KnownDevicesProblem.lost)
            Note(text: problem.message),
        ],
      ),
      _Step.gone => CallWindow(
        title: title,
        close: 'Close',
        children: [
          Semantics(
            liveRegion: true,
            child: MixedText([
              _checks.others.isEmpty && _checks.code == null
                  ? 'The call is over. Nothing was saved.'
                  : '$_name left the call. Nothing was saved.',
            ]),
          ),
        ],
      ),
    };
  }

  Widget _who(BuildContext context) => Row(
    spacing: 12,
    children: [
      Avatar(id: widget.person.userId, name: _name),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _name,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            if (_checks.guestSignOf(widget.person.userId) case final guest?)
              GuestMark(guest),
            if (_shown case final shown? when shown.username.isNotEmpty)
              Text(
                'Username ${shown.username}',
                style: TextStyle(fontSize: 14, color: context.palette.muted),
              ),
          ],
        ),
      ),
    ],
  );

  List<Widget> _comparison(BuildContext context, PersonCheck shown) {
    final ask = MixedText([
      'Ask $_name to press ',
      const Strong('Encrypted'),
      ' in the call, then ',
      const Strong('Compare codes'),
      ' beside your name. Then read the code to each other, all twelve groups.',
    ]);
    final code = Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: context.palette.code,
        borderRadius: context.palette.corners,
      ),
      child: CodeText(shown.code, readsGroups: true),
    );
    return [
      _who(context),
      // On the big screen, all of the code has to be there without scrolling.
      ...LargeForm.of(context) ? [code, ask] : [ask, code],
      Text(
        shown.canRemember
            ? 'Best over something other than Null9, or by voice if you know how '
                  "$_name sounds. You each confirm for yourselves, because your app "
                  "can't speak for $_name."
            : 'Best over something other than Null9, or by voice if you know how '
                  "$_name sounds. If the codes differ, don't say anything private in "
                  'this call.',
        style: TextStyle(
          fontSize: 14,
          height: 1.5,
          color: context.palette.muted,
        ),
      ),
    ];
  }
}
