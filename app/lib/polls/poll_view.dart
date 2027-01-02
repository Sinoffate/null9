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
import 'poll_parts.dart';
import 'poll_times.dart';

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

class _PollViewState extends State<PollView>
    with SendsChoice<PollView, Set<int>> {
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
    final before = wanted ?? poll.mine;
    choose(
      before.contains(at)
          ? before.difference({at})
          : poll.several
          ? {...before, at}
          : {at},
    );
  }

  @override
  bool isSame(Set<int> a, Set<int> b) => setEquals(a, b);

  @override
  Future<void> send(Set<int> choice) =>
      widget.session.vote(widget.message.id, choice);

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final wanted = this.wanted;
    final poll = wanted == null ? widget.poll : widget.poll.choosing(wanted);
    final small = TextStyle(fontSize: 14, height: 1.4, color: palette.muted);
    final all = poll.answers.fold(0, (sum, answer) => sum + answer.votes);
    final most = poll.answers.fold(
      1,
      (most, answer) => answer.votes > most ? answer.votes : most,
    );
    final end = endText(context, poll.endsAt, isOver: _isOver);
    return PollCard(
      children: [
        PollSign(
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
          AnswerRow(
            text: answer.text,
            votes: answer.votes,
            isMine: answer.mine,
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
              Text(_isOver ? 'Nobody voted' : 'Nobody voted yet', style: small)
            else
              VotersButton(
                poll.voters,
                onPressed: () => unawaited(
                  _showVotes(context, widget.session, widget.message),
                ),
              ),
          ],
        ),
      ],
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
      const PollSign('Poll'),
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
