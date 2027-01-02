import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../message_body/message_body.dart';
import '../screens/message_tile.dart' show emojiOfMessage;
import '../screens/parts.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'poll_times.dart';

String votesText(int count) => count == 1 ? '1 vote' : '$count votes';

/// The question of the poll in [message].
class _Question extends StatelessWidget {
  const _Question({
    required this.session,
    required this.message,
    this.isBold = false,
  });

  final Session session;
  final Message message;
  final bool isBold;

  @override
  Widget build(BuildContext context) => DefaultTextStyle.merge(
    style: TextStyle(fontWeight: isBold ? FontWeight.bold : null),
    child: MessageBody(
      text: message.words,
      mentionName: session.nameOf,
      emoji: emojiOfMessage(session, message),
      hasMoments: session.triesLater,
      hasSpoilers: session.triesLater,
    ),
  );
}

/// A poll where people vote.
class PollView extends StatefulWidget {
  const PollView({
    super.key,
    required this.session,
    required this.message,
    required this.poll,
  });

  final Session session;
  final Message message;

  /// The one in [message].
  final Poll poll;

  @override
  State<PollView> createState() => _PollViewState();
}

class _PollViewState extends State<PollView> {
  /// What the person chose, until the server has taken it.
  Set<int>? _wanted;
  bool _isSending = false;
  late bool _isOver = widget.poll.isOver;

  /// For the end, and for midnight, when "tomorrow" becomes "today".
  Timer? _nextChange;

  @override
  void initState() {
    super.initState();
    _waitForChange();
  }

  @override
  void didUpdateWidget(PollView old) {
    super.didUpdateWidget(old);
    if (old.poll == widget.poll) return;
    _isOver = widget.poll.isOver;
    _waitForChange();
  }

  @override
  void dispose() {
    _nextChange?.cancel();
    super.dispose();
  }

  /// [reached] is what the last wait was for. A timer can be a little early by the clock.
  void _waitForChange([DateTime? reached]) {
    _nextChange?.cancel();
    if (_isOver) return;
    var now = DateTime.now();
    if (reached != null && reached.isAfter(now)) now = reached;
    final end = widget.poll.endsAt;
    final midnight = DateTime(now.year, now.month, now.day + 1);
    final isEnd = !end.isAfter(midnight);
    final next = isEnd ? end : midnight;
    _nextChange = Timer(next.difference(now), () {
      setState(() => _isOver = isEnd);
      _waitForChange(next);
    });
  }

  void _press(int at) {
    final poll = widget.poll;
    final before = _wanted ?? poll.mine;
    setState(() {
      _wanted = before.contains(at)
          ? before.difference({at})
          : poll.several
          ? {...before, at}
          : {at};
    });
    if (!_isSending) unawaited(_send());
  }

  /// Sends what the person chose, and again if they chose something else meanwhile.
  Future<void> _send() async {
    final messenger = ScaffoldMessenger.of(context);
    _isSending = true;
    try {
      Set<int> sent;
      do {
        sent = _wanted!;
        await widget.session.vote(widget.message.id, sent);
      } while (!setEquals(sent, _wanted));
    } on ApiException catch (error) {
      if (messenger.mounted) {
        messenger.showSnackBar(SnackBar(content: Text(error.message)));
      }
    }
    _isSending = false;
    _wanted = null;
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final wanted = _wanted;
    final poll = wanted == null ? widget.poll : widget.poll.choosing(wanted);
    final small = TextStyle(fontSize: 14, height: 1.4, color: palette.muted);
    final all = poll.answers.fold(0, (sum, answer) => sum + answer.votes);
    final most = poll.answers.fold(
      1,
      (most, answer) => answer.votes > most ? answer.votes : most,
    );
    final end = endText(context, poll.endsAt, isOver: _isOver);
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.textScalerOf(context).scale(16) * 32.5,
        ),
        margin: const EdgeInsets.only(top: 2),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
        decoration: BoxDecoration(
          border: Border.all(color: palette.line),
          borderRadius: palette.corners,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            _PollSign(
              _isOver
                  ? 'Poll. It has ended'
                  : poll.several
                  ? 'Poll. Choose one or more'
                  : 'Poll. Choose one',
            ),
            _Question(
              session: widget.session,
              message: widget.message,
              isBold: true,
            ),
            for (final (at, answer) in poll.answers.indexed)
              _AnswerRow(
                answer: answer,
                share: all == 0 ? 0 : answer.votes / all,
                hasMost: _isOver && answer.votes == most,
                several: poll.several,
                onPressed: _isOver ? null : () => _press(at),
              ),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              children: [
                Text(
                  _isOver ? '$end.' : '$end. Everyone can see who chose what.',
                  style: small,
                ),
                if (poll.voters == 0)
                  Text(
                    _isOver ? 'Nobody voted' : 'Nobody voted yet',
                    style: small,
                  )
                else
                  TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: palette.text,
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                    ),
                    onPressed: () => unawaited(
                      _showVotes(context, widget.session, widget.message),
                    ),
                    child: Text(
                      poll.voters == 1
                          ? '1 person voted'
                          : '${poll.voters} people voted',
                      style: const TextStyle(
                        fontSize: 14,
                        decoration: TextDecoration.underline,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Says that something is a poll.
class _PollSign extends StatelessWidget {
  const _PollSign(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final muted = context.palette.muted;
    return Row(
      spacing: 6,
      children: [
        Icon(Icons.notes, size: 16, color: muted),
        Expanded(
          child: Text(text, style: TextStyle(fontSize: 14, color: muted)),
        ),
      ],
    );
  }
}

class _AnswerRow extends StatelessWidget {
  const _AnswerRow({
    required this.answer,
    required this.share,
    required this.hasMost,
    required this.several,
    required this.onPressed,
  });

  final PollAnswer answer;

  /// Of all votes, from 0 to 1.
  final double share;

  /// Whether nothing has more votes, once the poll is over.
  final bool hasMost;
  final bool several;

  /// Null once the poll is over.
  final VoidCallback? onPressed;

  IconData get _icon => switch ((several, answer.mine)) {
    (false, true) => Icons.check_circle_outline,
    (false, false) => Icons.circle_outlined,
    (true, true) => Icons.check_box_outlined,
    (true, false) => Icons.check_box_outline_blank,
  };

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isMine = answer.mine;
    final isTouch = defaultTargetPlatform == TargetPlatform.android;
    final text = StreamerScope.safeText(context, answer.text);
    return Semantics(
      container: true,
      enabled: onPressed != null,
      checked: isMine,
      inMutuallyExclusiveGroup: !several,
      onTap: onPressed,
      label: [
        text,
        votesText(answer.votes),
        if (isMine) 'your choice',
        if (hasMost) 'most votes',
      ].join(', '),
      excludeSemantics: true,
      child: SelectionContainer.disabled(
        child: Material(
          type: MaterialType.transparency,
          shape: RoundedRectangleBorder(
            borderRadius: palette.corners,
            side: isMine
                ? BorderSide(color: palette.accent, width: 2)
                : BorderSide(color: palette.muted),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: Stack(
              children: [
                Positioned.fill(
                  child: FractionallySizedBox(
                    alignment: AlignmentDirectional.centerStart,
                    widthFactor: share,
                    child: ColoredBox(
                      // Keeps the text readable in every theme.
                      color: palette.text.withValues(alpha: 0.16),
                    ),
                  ),
                ),
                ConstrainedBox(
                  constraints: BoxConstraints(minHeight: isTouch ? 48 : 40),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        // An empty circle would look as if it could be pressed.
                        if (onPressed != null || isMine) ...[
                          Icon(
                            _icon,
                            size: 20,
                            color: isMine ? palette.accent : palette.muted,
                          ),
                          const SizedBox(width: 10),
                        ],
                        Expanded(
                          // Puts the second text below the first when there is little room.
                          child: Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 10,
                            children: [
                              Text(
                                text,
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: isMine || hasMost
                                      ? FontWeight.bold
                                      : null,
                                ),
                              ),
                              if (hasMost)
                                const Text(
                                  'Most votes',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          '${answer.votes}',
                          style: const TextStyle(fontSize: 15),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A poll in a list of messages, where nobody votes.
class PollName extends StatelessWidget {
  const PollName({super.key, required this.session, required this.message});

  final Session session;
  final Message message;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 4,
    children: [
      const _PollSign('Poll'),
      _Question(session: session, message: message),
    ],
  );
}

/// Ends the poll of a message, if the person is sure.
Future<void> endPoll(
  BuildContext context,
  Session session,
  String messageId,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final isSure = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('End this poll now?'),
      content: const Text("Nobody can vote after that. It can't be undone."),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Keep it open'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('End it now'),
        ),
      ],
    ),
  );
  if (isSure != true) return;
  try {
    await session.endPoll(messageId);
  } on ApiException catch (error) {
    if (messenger.mounted) {
      messenger.showSnackBar(SnackBar(content: Text(error.message)));
    }
  }
}

Future<void> _showVotes(
  BuildContext context,
  Session session,
  Message message,
) => showDialog<void>(
  context: context,
  builder: (_) => _Votes(session: session, message: message),
);

/// Everyone who voted, under what they chose.
class _Votes extends StatefulWidget {
  const _Votes({required this.session, required this.message});

  final Session session;
  final Message message;

  @override
  State<_Votes> createState() => _VotesState();
}

class _VotesState extends State<_Votes> {
  late final Future<Poll> _poll = widget.session.api.votes(widget.message.id);

  Widget _answer(PollAnswer answer) {
    final ownId = widget.session.account.id;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Text(
          '${StreamerScope.safeText(context, answer.text)}, '
          '${votesText(answer.votes)}',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        if (answer.people.isNotEmpty)
          Text(
            [
              for (final person in answer.people)
                person.id == ownId ? 'you' : person.name,
            ].join(', '),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Who chose what'),
    content: SizedBox(
      width: 420,
      child: FutureBuilder(
        future: _poll,
        builder: (context, found) => switch (found) {
          AsyncSnapshot(:final Poll data) => SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 16,
              children: [
                _Question(session: widget.session, message: widget.message),
                for (final answer in data.answers) _answer(answer),
              ],
            ),
          ),
          AsyncSnapshot(:final ApiException error) => Problem(error.message),
          _ => const Text('Loading…'),
        },
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
    ],
  );
}
