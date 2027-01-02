import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../big_screen/pick.dart';
import '../permissions/parts.dart' show Muted, problemText;
import '../recording/recording_parts.dart' show namesInWords;
import '../screens/parts.dart';
import '../screens/sign_row.dart';
import '../state/session.dart';
import '../teams/split_window.dart';
import '../theme/palette.dart';
import 'call_waiting_list.dart';
import 'followed_list.dart';

const waitingIcon = Icons.people_outline;
const roundIcon = Icons.repeat;

/// Does something with the list, or says at the bottom of the screen why it did not work.
Future<void> tryOnList(
  BuildContext context,
  Session session,
  Future<void> Function() what,
) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await what();
  } on ApiException catch (error) {
    messenger.showSnackBar(
      SnackBar(content: Text(problemText(session, error))),
    );
  }
}

/// Says in the call who comes in next. A press opens the whole list.
class WaitingSign extends StatelessWidget {
  const WaitingSign({super.key, required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session.waiting,
    builder: (context, _) {
      final waiting = session.waiting;
      final list = waiting.list;
      if (list == null) return const SizedBox.shrink();
      final isNext = waiting.isNext;
      final (text, detail) = switch (list.next) {
        _ when waiting.turn != null => ('You play', ''),
        _ when isNext => ('Next in: you', ''),
        [] when list.waiting.isEmpty => ('Nobody waits', ''),
        [] => ('Nobody comes in next', ''),
        final next => ('Next in:', waiting.namesOf(next).join(', ')),
      };
      return CallSign(
        leading: const Icon(waitingIcon, size: 20),
        text: text,
        detail: detail,
        label: [
          'Waiting list',
          if (detail.isEmpty) text else '$text $detail',
        ].join(', '),
        isLoud: isNext,
        onPressed: () =>
            unawaited(showSplitWindow(context, session, opensWaiting: true)),
      );
    },
  );
}

/// The one thing that the list has to say to this person now, for the panel of the call: that
/// it is their turn, whether they want to join, or what just happened.
class WaitingPanel extends StatelessWidget {
  const WaitingPanel({super.key, required this.session});

  final Session session;

  static bool isFor(Session session) =>
      session.waiting.turn != null ||
      session.waiting.isAsking ||
      session.waiting.note != null;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session.waiting,
    builder: (context, _) {
      final waiting = session.waiting;
      final list = waiting.list;
      if (list == null || !isFor(session)) return const SizedBox.shrink();
      if (waiting.turn case final turn?) {
        return _Card(
          key: ObjectKey(turn),
          title: 'You play now',
          text: turnInWords(turn),
          actions: turnAnswers(context, session),
        );
      }
      if (waiting.isAsking) {
        return _Card(
          key: const ValueKey('asked'),
          title: waiting.question,
          text: '${list.seats} can play. Join, and Null9 keeps your place.',
          actions: [
            FilledButton(
              onPressed: () =>
                  unawaited(tryOnList(context, session, waiting.join)),
              child: const Text('Join'),
            ),
            OutlinedButton(
              onPressed: waiting.decline,
              child: const Text('No, thanks'),
            ),
          ],
        );
      }
      return _Card(
        key: const ValueKey('note'),
        text: waiting.note!.text,
        actions: [
          if (waiting.mayTakeNoteBack)
            OutlinedButton(
              onPressed: () =>
                  unawaited(tryOnList(context, session, waiting.takeBack)),
              child: const Text('Take it back'),
            ),
        ],
      );
    },
  );
}

/// "Tess went out. 5 play, and you are one of them."
String turnInWords(OwnTurn turn) => [
  if (turn.whoWentOut.isNotEmpty) turn.whoWentOut,
  turn.seats == 1
      ? 'Only you play.'
      : '${turn.seats} can play, and you are one of them.',
].join(' ');

/// Whether this person plays the round that they came in for.
List<Widget> turnAnswers(BuildContext context, Session session) => [
  for (final (isIn, text) in const [(true, "I'm in"), (false, 'Not now')])
    (isIn ? FilledButton.new : OutlinedButton.new)(
      onPressed: () => unawaited(
        tryOnList(context, session, () => session.waiting.answer(isIn: isIn)),
      ),
      child: Text(text),
    ),
];

/// That it is this person's turn, for a screen without the panel of the call.
class OwnTurnNote extends StatefulWidget {
  const OwnTurnNote({super.key, required this.session});

  final Session session;

  @override
  State<OwnTurnNote> createState() => _OwnTurnNoteState();
}

class _OwnTurnNoteState extends State<OwnTurnNote> {
  /// The one that the person put away without an answer.
  OwnTurn? _closed;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session.waiting,
    builder: (context, _) {
      final turn = widget.session.waiting.turn;
      if (turn == null || turn == _closed) return const SizedBox.shrink();
      return Padding(
        padding: context.palette.notice,
        child: Note(
          icon: waitingIcon,
          title: 'You play now.',
          text: turnInWords(turn),
          isBelow: true,
          action: Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 8,
            children: [
              Careful(
                child: TextButton(
                  onPressed: () => setState(() => _closed = turn),
                  child: const Text('Later'),
                ),
              ),
              ...turnAnswers(context, widget.session).reversed,
            ],
          ),
        ),
      );
    },
  );
}

class _Card extends StatelessWidget {
  const _Card({
    super.key,
    this.title,
    required this.text,
    required this.actions,
  });

  final String? title;
  final String text;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      container: true,
      liveRegion: true,
      explicitChildNodes: true,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: palette.panel,
          borderRadius: palette.corners,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 4,
          children: [
            if (title case final title?)
              Text(
                title,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: palette.text,
                ),
              ),
            Text(
              text,
              style: TextStyle(
                fontSize: 14,
                color: title == null ? palette.text : palette.muted,
              ),
            ),
            if (actions.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Wrap(spacing: 8, runSpacing: 8, children: actions),
              ),
          ],
        ),
      ),
    );
  }
}

/// Who plays and who waits, for someone who sees the channel and is not in its call.
class OutsideList extends StatefulWidget {
  const OutsideList({
    required ValueKey<String> super.key,
    required this.session,
    required this.channel,
  });

  final Session session;
  final Channel channel;

  static bool isShown(Session session) =>
      session.triesLater &&
      !session.isGuest &&
      (session.server?.hasWaitingList ?? false);

  @override
  State<OutsideList> createState() => _OutsideListState();
}

class _OutsideListState extends State<OutsideList> {
  late final _followed = FollowedList(widget.session, widget.channel.id);

  @override
  void dispose() {
    _followed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _followed,
    builder: (context, _) {
      final list = _followed.list;
      if (list == null) return const SizedBox.shrink();
      String names(Iterable<String> ids) => namesInWords([
        for (final id in ids)
          id == widget.session.account.id ? 'you' : widget.session.nameOf(id),
      ]);
      final palette = context.palette;
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: palette.panel,
          borderRadius: palette.corners,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 6,
          children: [
            Semantics(
              header: true,
              child: const Text(
                'Waiting list',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ),
            if (list.playing.isNotEmpty)
              Text(
                'Play now: ${names([for (final one in list.playing) one.userId])}',
              ),
            Text(
              list.waiting.isEmpty
                  ? 'Nobody waits.'
                  : 'Wait: ${names([for (final one in list.waiting) one.userId])}',
            ),
            Muted(
              widget.channel.may('connect')
                  ? 'Join ${widget.channel.name} to get a place.'
                  : 'You can read the list, but not join it.',
            ),
          ],
        ),
      );
    },
  );
}
