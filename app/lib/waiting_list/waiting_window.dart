import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../permissions/parts.dart' show Muted, askFirst, problemText;
import '../screens/call_places.dart';
import '../screens/message_tile.dart' show timeOf;
import '../screens/parts.dart';
import '../state/session.dart';
import '../teams/team_parts.dart';
import '../theme/palette.dart';
import 'call_waiting_list.dart';
import 'models.dart';
import 'waiting_parts.dart';

/// The waiting list of the call, in the window that also has the teams.
class WaitingWindow extends StatefulWidget {
  const WaitingWindow({super.key, required this.session, required this.tabs});

  final Session session;
  final Widget tabs;

  @override
  State<WaitingWindow> createState() => _WaitingWindowState();
}

class _WaitingWindowState extends State<WaitingWindow> {
  /// A few presses on a number are one change.
  static const _settled = Duration(milliseconds: 600);

  Session get _session => widget.session;
  CallWaitingList get _waiting => _session.waiting;

  /// The numbers as this person just set them. Null for those of the list.
  ({int seats, int change})? _numbers;
  Timer? _sending;
  bool _isBusy = false;
  String? _problem;

  /// Whether the press that failed was "Round over".
  bool _isRoundOver = false;

  @override
  void dispose() {
    if (_sending?.isActive ?? false) {
      _sending!.cancel();
      unawaited(_send().catchError((_) {}));
    }
    super.dispose();
  }

  Future<void> _do(
    Future<void> Function() what, {
    bool isRoundOver = false,
  }) async {
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    String? problem;
    try {
      await what();
    } on ApiException catch (error) {
      problem = isRoundOver && error.problem != ApiProblem.forbidden
          ? 'The round did not end. Nothing changed.'
          : problemText(_session, error);
    }
    if (!mounted) return;
    setState(() {
      _isBusy = false;
      _problem = problem;
      _isRoundOver = isRoundOver;
    });
  }

  VoidCallback? _on(Future<void> Function() what, {bool isRoundOver = false}) =>
      _isBusy ? null : () => unawaited(_do(what, isRoundOver: isRoundOver));

  void _set(int seats, int change) {
    setState(() => _numbers = (seats: seats, change: min(seats, change)));
    if (_waiting.list == null) return;
    _sending?.cancel();
    _sending = Timer(_settled, () => unawaited(_do(_send)));
  }

  Future<void> _send() async {
    final (:seats, :change) = _numbers!;
    try {
      await _waiting.resize(seats: seats, change: change);
    } finally {
      if (mounted && !(_sending?.isActive ?? false)) {
        setState(() => _numbers = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_waiting, _session]),
    builder: (context, _) {
      final list = _waiting.list;
      final problem = _problem;
      final children = [
        widget.tabs,
        if (!_waiting.isConnected)
          _Line(
            icon: Icons.sync,
            text: _waiting.isOnList
                ? 'Reconnecting. Your place stays.'
                : 'Reconnecting.',
          )
        else if (!_waiting.isLoaded)
          const Muted('Loading the list.'),
      ];
      final last = [
        if (problem != null)
          if (_isRoundOver)
            _Line(
              icon: Icons.warning_amber_rounded,
              text: problem,
              action: FilledButton(
                onPressed: _on(_waiting.endRound, isRoundOver: true),
                child: const Text('Try again'),
              ),
            )
          else
            Problem(problem),
      ];
      return list == null
          ? _start(children, last)
          : _running(list, children, last);
    },
  );

  Widget _start(List<Widget> first, List<Widget> last) {
    final (:seats, :change) = _numbers ?? (seats: 5, change: 1);
    final mayStart = _waiting.mayTakePart;
    return CallWindow(
      title: 'Split into teams',
      width: 712,
      actions: [
        if (mayStart)
          FilledButton(
            onPressed: !_waiting.isLoaded || !_waiting.isConnected
                ? null
                : _on(() async {
                    await _waiting.start(seats: seats, change: change);
                    _numbers = null;
                  }),
            child: const Text('Start a list'),
          ),
      ],
      children: [
        ...first,
        const Muted(
          'More people than places? Null9 keeps the line, and says who is next.',
        ),
        if (mayStart)
          _Numbers(seats: seats, change: change, onChanged: _set)
        else
          const Muted('You may not start a list here.'),
        ...last,
      ],
    );
  }

  Widget _running(WaitingList list, List<Widget> first, List<Widget> last) {
    final isNarrow = MediaQuery.sizeOf(context).width < phoneWidth;
    final isOn = _waiting.isOnList;
    final mayPress = isOn && _waiting.mayTakePart;
    final (:seats, :change) =
        _numbers ?? (seats: list.seats, change: list.change);
    final canPress = _waiting.isConnected && _sending?.isActive != true;
    final onRoundOver = canPress
        ? _on(_waiting.endRound, isRoundOver: true)
        : null;
    final roundOver = mayPress
        ? (list.next.isEmpty ? OutlinedButton.icon : FilledButton.icon)(
            onPressed: onRoundOver,
            icon: const Icon(roundIcon, size: 18),
            label: const Text('Round over'),
          )
        : null;
    final numbers = mayPress
        ? _Numbers(
            seats: seats,
            change: change,
            isNarrow: isNarrow,
            onChanged: _waiting.isConnected ? _set : null,
          )
        : Muted(
            '$seats can play. $change ${change == 1 ? 'changes' : 'change'} '
            'after a round.',
          );
    final then = _whatHappens(list);
    return CallWindow(
      title: 'Split into teams',
      width: 712,
      actions: [if (isNarrow) ?roundOver],
      children: [
        ...first,
        // On a phone the panel of the call stays in sight, and asks it there.
        if (!isNarrow || _waiting.turn == null) ?_own(list),
        if (!isNarrow) numbers,
        TeamColumns(
          isNarrow: isNarrow,
          perRow: 2,
          children: [
            _Column(
              title: 'Play now',
              children: [
                for (final player in list.playing) _player(list, player),
              ],
            ),
            _Column(
              title: 'Wait',
              children: [
                for (final (at, waiter) in list.waiting.indexed)
                  _waiter(list, waiter, at + 1),
                if (list.waiting.isEmpty)
                  const Muted('Nobody waits. Everyone on the list plays.'),
                if (!isNarrow && roundOver != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: roundOver,
                  ),
                if (then.isNotEmpty) Muted(then),
              ],
            ),
          ],
        ),
        ...last,
        ?_lastStep(list),
        if (isNarrow) numbers,
        Muted(
          'Everyone who can see ${_session.callChannel?.name ?? 'the channel'} '
          'can read this list. It goes 10 minutes after the call is empty.',
        ),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 12,
          runSpacing: 8,
          children: [
            Wrap(
              spacing: 12,
              children: [
                if (isOn && _waiting.turn == null && !_waiting.isSittingOut)
                  TextButton(
                    onPressed: _on(() => _waiting.answer(isIn: false)),
                    child: const Text('Not now'),
                  ),
                if (isOn)
                  TextButton(
                    onPressed: _on(_waiting.leave),
                    child: const Text('Take me off the list'),
                  ),
              ],
            ),
            if (_waiting.mayEnd)
              TextButton(
                onPressed: () => unawaited(_end(list)),
                child: const Text('End the list'),
              ),
          ],
        ),
      ],
    );
  }

  Future<void> _end(WaitingList list) => askFirst(
    context,
    _session,
    title: 'End the list for everyone?',
    text:
        '${list.playing.length} ${list.playing.length == 1 ? 'plays' : 'play'} '
        'and ${list.waiting.length} ${list.waiting.length == 1 ? 'waits' : 'wait'}. '
        'The order is deleted. The call goes on.',
    action: 'End it',
    onAction: _waiting.end,
  );

  /// What "Round over" will do.
  String _whatHappens(WaitingList list) {
    if (list.waiting.isEmpty) return '';
    final WaitingList(:next, :goingOut) = list;
    if (next.isEmpty) return 'Nobody can come in now, so nobody changes.';
    if (goingOut.isEmpty) {
      return '${_waiting.say(next, 'comes in', 'come in')}.';
    }
    final count = goingOut.length;
    return count < list.change && goingOut.length == next.length
        ? '${next.length} can come in, so $count '
              '${count == 1 ? 'changes' : 'change'} this time: '
              '${_waiting.say(goingOut, 'goes', 'go')} out.'
        : '${_waiting.say(goingOut, 'goes', 'go')} to the end of the line, and '
              '${_waiting.say(next, 'comes', 'come')} in.';
  }

  /// What this person can say for themselves.
  Widget? _own(WaitingList list) {
    if (!_waiting.isOnList) {
      return _waiting.mayTakePart
          ? _Line(
              icon: Icons.visibility_outlined,
              text: 'You are not on the list.',
              action: FilledButton(
                onPressed: _on(_waiting.join),
                child: const Text('Put me on it'),
              ),
            )
          : const _Line(
              icon: Icons.visibility_outlined,
              text: 'You can read the list, but not join it.',
            );
    }
    if (_waiting.isSittingOut) {
      return _Line(
        icon: Icons.weekend_outlined,
        text: 'You sit out. Your place is number ${_waiting.ownPlace}.',
        action: FilledButton(
          onPressed: _on(_waiting.comeBack),
          child: const Text("I'm back"),
        ),
      );
    }
    if (_waiting.turn != null) {
      return _Line(
        icon: waitingIcon,
        text: 'You play now.',
        action: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton(
              onPressed: _on(() => _waiting.answer(isIn: true)),
              child: const Text("I'm in"),
            ),
            OutlinedButton(
              onPressed: _on(() => _waiting.answer(isIn: false)),
              child: const Text('Not now'),
            ),
          ],
        ),
      );
    }
    return null;
  }

  Widget _player(WaitingList list, Player player) {
    final id = player.userId;
    final instead = _waiting.insteadOf(player);
    return _Person(
      key: ValueKey(id),
      session: _session,
      id: id,
      about: !_waiting.isHere(id)
          ? 'Not in the call'
          : !player.hasAnswered
          ? 'Has not answered yet'
          : switch (player.rounds) {
              0 => 'Plays',
              1 => '1 round',
              final rounds => '$rounds rounds in a row',
            },
      end: instead != null
          ? OutlinedButton(
              onPressed: _on(() => _waiting.replace(id)),
              child: Text('Take ${_waiting.nameOf(instead)} instead'),
            )
          : list.goingOut.contains(id)
          ? const _Then(Icons.logout, 'Goes out next')
          : null,
    );
  }

  Widget _waiter(WaitingList list, Waiter waiter, int place) {
    final id = waiter.userId;
    return _Person(
      key: ValueKey(id),
      session: _session,
      id: id,
      place: place,
      about: waiter.sitsOut
          ? 'Not now. Keeps this place'
          : _waiting.isHere(id)
          ? 'Waits'
          : 'Not in the call',
      end: list.next.contains(id)
          ? const _Then(Icons.login, 'Comes in next')
          : null,
    );
  }

  Widget? _lastStep(WaitingList list) {
    final last = list.lastStep;
    if (last == null) return null;
    final by = _waiting.nameOf(last.userId);
    final at = _waiting.lastStepAt;
    final what = switch (last.kind) {
      StepKind.roundOver => '$by pressed "Round over"',
      StepKind.replaced => '$by took the next one instead',
      StepKind.changed => '$by changed the numbers',
      StepKind.takenBack => '$by took the last step back',
      StepKind.other => '$by changed the list',
    };
    return _Line(
      icon: Icons.check_circle_outline,
      text: at == null ? what : '$what at ${timeOf(context, at)}',
      action: _waiting.mayTakeBack
          ? TextButton(
              onPressed: _on(_waiting.takeBack),
              child: const Text('Take it back'),
            )
          : null,
    );
  }
}

/// How many can play, and how many change after a round.
class _Numbers extends StatelessWidget {
  const _Numbers({
    required this.seats,
    required this.change,
    required this.onChanged,
    this.isNarrow = true,
  });

  final int seats;
  final int change;
  final bool isNarrow;
  final void Function(int seats, int change)? onChanged;

  @override
  Widget build(BuildContext context) {
    final set = onChanged;
    return TeamColumns(
      isNarrow: isNarrow,
      perRow: 2,
      children: [
        _number(
          'How many can play',
          CountStepper(
            value: seats,
            most: WaitingList.mostSeats,
            fewer: 'Fewer can play',
            more: 'More can play',
            label: '$seats can play',
            onChanged: set == null ? null : (seats) => set(seats, change),
          ),
        ),
        _number(
          'How many change after a round',
          CountStepper(
            value: change,
            most: seats,
            fewer: 'Fewer change',
            more: 'More change',
            label: '$change ${change == 1 ? 'changes' : 'change'}',
            onChanged: set == null ? null : (change) => set(seats, change),
          ),
        ),
      ],
    );
  }

  static Widget _number(String text, Widget stepper) => Wrap(
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 12,
    runSpacing: 4,
    children: [
      Text(text, style: const TextStyle(fontSize: 16)),
      stepper,
    ],
  );
}

class _Column extends StatelessWidget {
  const _Column({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 6,
    children: [
      Semantics(
        header: true,
        child: Text(
          title,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.bold,
            color: context.palette.muted,
          ),
        ),
      ),
      ...children,
    ],
  );
}

/// Someone on the list.
class _Person extends StatelessWidget {
  const _Person({
    super.key,
    required this.session,
    required this.id,
    this.place,
    required this.about,
    this.end,
  });

  final Session session;
  final String id;

  /// Among those who wait. Null for someone who plays.
  final int? place;
  final String about;
  final Widget? end;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return MergeSemantics(
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: palette.main,
          borderRadius: palette.corners,
        ),
        child: Row(
          spacing: 10,
          children: [
            if (place case final place?)
              Text('$place', style: TextStyle(color: palette.muted)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  TeamName(session: session, id: id),
                  Padding(
                    padding: const EdgeInsets.only(left: 36),
                    child: Text(
                      about,
                      style: TextStyle(fontSize: 14, color: palette.muted),
                    ),
                  ),
                ],
              ),
            ),
            if (end case final end?) Flexible(child: end),
          ],
        ),
      ),
    );
  }
}

/// What happens to someone when the round is over.
class _Then extends StatelessWidget {
  const _Then(this.icon, this.text);

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: MainAxisAlignment.end,
    spacing: 6,
    children: [
      Icon(icon, size: 16),
      Flexible(
        child: Text(
          text,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
        ),
      ),
    ],
  );
}

/// One line with an icon, and maybe something to press.
class _Line extends StatelessWidget {
  const _Line({required this.icon, required this.text, this.action});

  final IconData icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    liveRegion: true,
    explicitChildNodes: true,
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 8,
      children: [
        Text.rich(
          TextSpan(
            children: [
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: Icon(icon, size: 18),
                ),
              ),
              TextSpan(text: text),
            ],
          ),
          style: const TextStyle(fontSize: 16),
        ),
        ?action,
      ],
    ),
  );
}
