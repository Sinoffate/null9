import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../certificates/card_order.dart';
import '../screens/call_places.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../two_factor/models.dart';
import '../two_factor/two_factor_dialogs.dart';
import 'models.dart';
import 'stand_in_api.dart';
import 'stand_in_notices.dart';
import 'stand_in_parts.dart';
import 'stand_in_words.dart';

/// Everything that someone can do as the stand-in of a server, or as whoever was asked.
Future<void> showStandInWindow(
  BuildContext context,
  String serverId,
  StandInMemory memory,
) => showCallWindow(context, _StandInWindow(serverId, memory));

/// Gives a server back to whoever owned it before.
Future<void> showTakeBackWindow(
  BuildContext context,
  String serverId,
  StandInMemory memory,
) => showCallWindow(context, _TakeBackWindow(serverId, memory));

/// Says to an administrator what is going on, and what to do if it looks wrong.
Future<void> showStepInAbout(BuildContext context, StandInNote note) =>
    showCallWindow(
      context,
      CallWindow(
        title: '${note.person} is stepping in for ${note.owner}',
        close: 'Close',
        children: [
          Text(
            '${note.owner} picked ${note.person} as stand-in. ${note.owner} '
            'has been away for a long time, and ${note.person} pressed '
            '"Step in".',
            style: _words,
          ),
          Fact(
            Icons.undo,
            'If ${note.owner} uses Null9 once, it is called off',
          ),
          Fact(
            Icons.warning_amber_rounded,
            'Does it look wrong?',
            detail:
                'Ask ${note.person} in another way. If someone took their '
                'account, remove it from the server. That ends this.',
          ),
        ],
      ),
    );

const _words = TextStyle(fontSize: 16, height: 1.5);

/// Keeps how this person proves who they are, for a window that asks.
mixin _KnowsSecondStep<T extends StatefulWidget> on State<T> {
  late final Session session = CallPlaces.of(context).session;
  TwoFactorStatus? status;
  String? statusProblem;

  @override
  void initState() {
    super.initState();
    unawaited(loadStatus());
  }

  Future<void> loadStatus() async {
    try {
      status = await session.api.twoFactor();
      statusProblem = null;
    } on ApiException catch (error) {
      statusProblem = error.message;
    }
    if (mounted) setState(() {});
  }

  Future<void> turnOn() async {
    final known = status;
    if (known == null) return;
    await showDialog<void>(
      context: context,
      builder: (_) => TurnOnTwoFactor(session: session, status: known),
    );
    if (mounted) await loadStatus();
  }

  /// Until [status] is known.
  List<Widget> get waiting => [
    if (statusProblem case final problem?) ...[
      Problem(problem),
      OutlinedButton(onPressed: loadStatus, child: const Text('Try again')),
    ] else
      const Text('Loading…', style: _words),
  ];
}

class _StandInWindow extends StatefulWidget {
  const _StandInWindow(this.serverId, this.memory);

  final String serverId;
  final StandInMemory memory;

  @override
  State<_StandInWindow> createState() => _StandInWindowState();
}

class _StandInWindowState extends State<_StandInWindow> with _KnowsSecondStep {
  bool _isSteppingIn = false;
  bool _isBusy = false;
  String? _problem;

  (StandInApi, String) get _do => (session.api.standIns, widget.serverId);

  /// Does something that takes no password.
  Future<void> _attempt(Future<void> Function() action) async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      await action();
      await session.standIns.load();
    } on ApiException catch (error) {
      _problem = explainStandIn(error);
    }
    if (mounted) setState(() => _isBusy = false);
  }

  Future<void> _end() async {
    final (api, server) = _do;
    widget.memory.endsItself(server);
    await api.end(server);
    await session.standIns.load();
    if (mounted) Navigator.pop(context);
  }

  Future<void> _accept(String password, Proof? proof) async {
    final (api, server) = _do;
    await api.accept(server, password, proof: proof);
    await session.standIns.load();
  }

  Future<void> _stepIn(String password, Proof? proof) async {
    final (api, server) = _do;
    await api.stepIn(server, password, proof: proof);
    await session.standIns.load();
    if (mounted) setState(() => _isSteppingIn = false);
  }

  String _explain(ApiException error, StandIn one) => switch (error.problem) {
    ApiProblem.notYet =>
      "You can't step in yet. ${one.owner.displayName} may have been here in "
          'the meantime.',
    ApiProblem.secondStepFirst ||
    ApiProblem.notFound ||
    ApiProblem.appTooOld => explainStandIn(error),
    _ => explainCode(error),
  };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([session, session.standIns]),
    builder: (context, _) => switch (session.standIns.on(widget.serverId)) {
      final one? when one.part == StandInPart.standIn => switch (one.phase) {
        StandInPhase.asked => _asked(one),
        StandInPhase.waiting when _isSteppingIn && one.canStepIn => _confirm(
          one,
        ),
        _ => _state(one),
      },
      _ => const CallWindow(
        title: 'Stand-in',
        close: 'Close',
        children: [
          Text("You are not this server's stand-in any more.", style: _words),
        ],
      ),
    },
  );

  Widget _asked(StandIn one) {
    final owner = one.owner.displayName;
    final title = 'Be the stand-in for ${one.serverName}?';
    final known = status;
    if (known != null && known.isOn) {
      return PasswordAndProof(
        session: session,
        status: known,
        title: title,
        action: 'Yes, I will',
        purpose: CardPurpose.acceptStandIn,
        actsOnEnter: false,
        cancel: 'No, thanks',
        onCancel: _end,
        onAction: _accept,
        explain: (error) => _explain(error, one),
        frame: (children, buttons) =>
            CallWindow(title: title, actions: buttons, children: children),
        about: [
          Text(
            "If $owner doesn't use Null9 for a long time, you can step in. "
            '$owner has chosen 30, 60 or 90 days. 14 days later you own '
            '${one.serverName}.',
            style: _words,
          ),
          const Fact(
            Icons.tag,
            'You could then read every channel,',
            detail: 'also the hidden ones and what was written there before',
          ),
          Fact(
            Icons.lock_outline,
            "You never get $owner's private messages, password or account",
          ),
          Fact(Icons.undo, '$owner can take it back for 30 days'),
          const Fact(
            Icons.dns_outlined,
            'The machine is not part of it',
            detail: 'Whoever runs it goes on doing that',
          ),
          const Text(
            'You can stop being the stand-in at any time. Until you step in, '
            'nothing changes for you.',
            style: _words,
          ),
        ],
      );
    }
    return CallWindow(
      title: title,
      actions: [_plain('No, thanks', () => _attempt(_end))],
      children: [
        if (known == null)
          ...waiting
        else
          ..._secondStep(
            'First turn on a second step',
            'With only a password, someone who learns yours could get this '
                'server.',
          ),
        if (_problem case final problem?) Problem(problem),
      ],
    );
  }

  Widget _confirm(StandIn one) {
    final owner = one.owner.displayName;
    final title = 'Step in for $owner?';
    final known = status;
    void back() => setState(() => _isSteppingIn = false);
    if (known == null || !known.isOn) {
      return CallWindow(
        title: title,
        actions: [_plain('Not now', back)],
        children: known == null
            ? waiting
            : _secondStep(
                'First turn on a second step',
                'With only a password, someone who learns yours could get '
                    'this server.',
              ),
      );
    }
    return PasswordAndProof(
      session: session,
      status: known,
      title: title,
      action: 'Step in',
      purpose: CardPurpose.stepIn,
      actsOnEnter: false,
      cancel: 'Not now',
      onCancel: () async => back(),
      onAction: _stepIn,
      explain: (error) => _explain(error, one),
      frame: (children, buttons) =>
          CallWindow(title: title, actions: buttons, children: children),
      about: [
        const Fact(
          Icons.schedule,
          '14 more days begin',
          detail: 'Only days on which the server runs are counted',
        ),
        Fact(
          Icons.notifications_outlined,
          '$owner gets a notice on every device,',
          detail: 'now, every 3 days and on the last day',
        ),
        Fact(Icons.undo, 'If $owner uses Null9 once, it is called off'),
        const Fact(Icons.people_outline, 'Administrators see that it runs'),
      ],
    );
  }

  Widget _state(StandIn one) {
    final owner = one.owner.displayName;
    final (api, server) = _do;
    final isStepping = one.phase == StandInPhase.stepping;
    final timeout = session.detailsOf(server)?.timedOutUntil;
    final stop = _plain('Stop being the stand-in', () => _attempt(_end));
    return CallWindow(
      title: 'Stand-in for ${one.serverName}',
      close: one.canStepIn && !isStepping ? null : 'Close',
      before: isStepping
          ? _plain('Call it off', () => _attempt(() => api.callOff(server)))
          : stop,
      actions: [
        if (one.canStepIn && !isStepping)
          FilledButton(
            onPressed: _isBusy
                ? null
                : () => setState(() {
                    _isSteppingIn = true;
                    _problem = null;
                  }),
            child: const Text('Step in…'),
          ),
      ],
      children: [
        PersonLine(one.owner, detail: 'Owner of ${one.serverName}'),
        if (isStepping) ...[
          Facts([
            Fact(
              Icons.schedule,
              'You own ${one.serverName} ${inDays(one.daysLeft ?? 1)}',
              detail: "If $owner doesn't come back before",
            ),
          ]),
          if (status case final known? when !known.isOn)
            ..._secondStep(
              'Your second step is off',
              'You get the server once it is on again.',
            ),
          if (timeout != null && timeout.isAfter(DateTime.now()))
            const Fact(
              Icons.schedule,
              'You have a timeout here',
              detail: 'You get the server once it is over.',
            ),
        ] else
          Text(
            one.canStepIn
                ? '$owner has not used Null9 for a long time. You can step in '
                      'now, or wait as long as you like.'
                : 'You are the stand-in. If $owner is away for a long time, '
                      'you can step in here. Null9 tells you then.',
            style: _words,
          ),
        if (_problem case final problem?) Problem(problem),
      ],
    );
  }

  Widget _plain(String text, VoidCallback onPressed) =>
      OutlinedButton(onPressed: _isBusy ? null : onPressed, child: Text(text));

  List<Widget> _secondStep(String title, String why) => [
    Fact(Icons.shield_outlined, title, detail: why),
    Align(
      alignment: Alignment.centerLeft,
      child: FilledButton(onPressed: turnOn, child: const Text('Turn it on…')),
    ),
  ];
}

class _TakeBackWindow extends StatefulWidget {
  const _TakeBackWindow(this.serverId, this.memory);

  final String serverId;
  final StandInMemory memory;

  @override
  State<_TakeBackWindow> createState() => _TakeBackWindowState();
}

class _TakeBackWindowState extends State<_TakeBackWindow>
    with _KnowsSecondStep {
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session.standIns,
    builder: (context, _) {
      final way = session.standIns.wayBackOn(widget.serverId);
      if (way == null || way.oldOwner.id != session.account.id) {
        return const CallWindow(
          title: "You can't take it back any more",
          close: 'Close',
          children: [
            Text(
              'The 30 days are over, or it is yours already.',
              style: _words,
            ),
          ],
        );
      }
      final title = 'Take ${way.serverName} back?';
      final known = status;
      if (known == null) {
        return CallWindow(title: title, close: 'Not now', children: waiting);
      }
      final other = way.newOwner.displayName;
      return PasswordAndProof(
        session: session,
        status: known,
        title: title,
        action: 'Take it back',
        purpose: CardPurpose.takeBack,
        actsOnEnter: false,
        cancel: 'Not now',
        explain: (error) => error.problem == ApiProblem.notFound
            ? "You can't take it back any more. The 30 days are over."
            : explainCode(error),
        frame: (children, buttons) =>
            CallWindow(title: title, actions: buttons, children: children),
        onAction: (password, proof) async {
          await session.api.standIns.takeBack(
            way.serverId,
            password,
            proof: proof,
          );
          widget.memory.tookBack(way.serverId);
          if (context.mounted) Navigator.pop(context);
          await session.standIns.load();
          await session.reload();
        },
        about: [
          Text(
            'You were away for a long time, and $other stepped in.',
            style: _words,
          ),
          Fact(Icons.undo, 'You own ${way.serverName} again at once'),
          Fact(
            Icons.person_outline,
            '$other stays as a member, with the roles that $other has',
          ),
          Fact(Icons.history, 'What $other changed stays changed'),
          const Fact(
            Icons.info_outline,
            'It works only once',
            detail: 'After that there is no stand-in, until you pick one',
          ),
        ],
      );
    },
  );
}
