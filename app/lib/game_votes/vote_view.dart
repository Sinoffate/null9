import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../events/event_clock.dart';
import '../events/event_parts.dart';
import '../polls/poll_parts.dart';
import '../polls/poll_times.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'game_vote.dart';
import 'vote_words.dart';

const _gamesIcon = Icons.sports_esports_outlined;
const _timesIcon = Icons.calendar_today_outlined;

/// A vote on a game night, or what came out of it.
class GameVoteView extends StatefulWidget {
  const GameVoteView({
    super.key,
    required this.session,
    required this.message,
    required this.vote,
  });

  final Session session;
  final Message message;

  /// The one in [message].
  final GameVote vote;

  @override
  State<GameVoteView> createState() => _GameVoteViewState();
}

class _GameVoteViewState extends State<GameVoteView>
    with SendsChoice<GameVoteView, VoteChoice> {
  Session get _session => widget.session;

  @override
  bool isSame(VoteChoice a, VoteChoice b) =>
      setEquals(a.games, b.games) && setEquals(a.times, b.times);

  @override
  Future<void> send(VoteChoice choice) =>
      _session.voteOnGames(widget.message.id, choice);

  static Set<int> _turned(Set<int> places, int at) =>
      places.contains(at) ? places.difference({at}) : {...places, at};

  void _press({int? game, int? time}) {
    final (:games, :times) = wanted ?? widget.vote.mine;
    choose((
      games: game == null ? games : _turned(games, game),
      times: time == null ? times : _turned(times, time),
    ));
  }

  List<Widget> _part<T extends VoteOption>(
    String title,
    IconData icon,
    List<T> options, {
    required int voters,
    required String Function(T option) text,
    required void Function(int at)? onPressed,
  }) => [
    _PartTitle(title, icon),
    for (final (at, option) in options.indexed)
      AnswerRow(
        text: text(option),
        votes: option.votes,
        isMine: option.mine,
        share: voters == 0 ? 0 : option.votes / voters,
        onPressed: onPressed == null ? null : () => onPressed(at),
      ),
  ];

  List<Widget> _voting(BuildContext context, DateTime now) {
    final wanted = this.wanted;
    final vote = wanted == null ? widget.vote : widget.vote.choosing(wanted);
    final isOver = vote.isOver(now);
    final server = _session.server;
    final until = ([
      ?server?.timedOutUntil,
      ?server?.writesAt,
    ]..sort()).lastOrNull;
    final wasBefore = server?.writesAt == null;
    final mayVote = !isOver && until == null;
    return [
      PollSign(
        isOver
            ? 'Game night vote. It has ended'
            : mayVote
            ? 'Game night vote. Choose all that suit you'
            : 'Game night vote',
      ),
      _Title(voteTitle(vote)),
      if (vote.times case [final only])
        Text(
          voteTimeText(context, only.startsAt, now),
          style: const TextStyle(fontSize: 16),
        ),
      if (vote.games.length > 1)
        ..._part(
          'Games',
          _gamesIcon,
          vote.games,
          voters: vote.voters,
          text: (game) => game.name,
          onPressed: mayVote ? (at) => _press(game: at) : null,
        ),
      if (vote.times.length > 1)
        ..._part(
          'Times',
          _timesIcon,
          vote.times,
          voters: vote.voters,
          text: (time) => voteTimeText(context, time.startsAt, now),
          onPressed: mayVote ? (at) => _press(time: at) : null,
        ),
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        children: [
          _Small(
            isOver
                ? 'The votes are being counted.'
                : until != null
                ? _untilText(
                    context,
                    until.toLocal(),
                    now,
                    wasBefore: wasBefore,
                  )
                : '${endText(context, vote.endsAt, isOver: false, now: now)}. '
                      'Everyone can see who chose what.',
          ),
          if (vote.voters == 0)
            _Small(isOver ? 'Nobody voted' : 'Nobody voted yet')
          else
            VotersButton(vote.voters, onPressed: _showVotes),
        ],
      ),
    ];
  }

  static String _untilText(
    BuildContext context,
    DateTime end,
    DateTime now, {
    required bool wasBefore,
  }) =>
      'You can vote ${wasBefore ? 'again ' : ''}'
      '${DateUtils.isSameDay(end, now) ? 'at ${TimeOfDay.fromDateTime(end).format(context)}' : 'on ${voteTimeInText(context, end, now)}'}.';

  void _showVotes() => unawaited(
    showDialog<void>(
      context: context,
      builder: (_) => _Votes(session: _session, message: widget.message),
    ),
  );

  Widget _votesLink() => TextButton(
    style: TextButton.styleFrom(
      foregroundColor: context.palette.text,
      padding: const EdgeInsets.symmetric(horizontal: 4),
    ),
    onPressed: _showVotes,
    child: const Text(
      'Show the votes',
      style: TextStyle(fontSize: 16, decoration: TextDecoration.underline),
    ),
  );

  String _endedText(BuildContext context, DateTime now) => [
    '${endText(context, widget.vote.endsAt, isOver: true, now: now)}.',
    if (widget.vote.voters > 0) '${votersText(widget.vote.voters)}.',
  ].join(' ');

  List<Widget> _won(BuildContext context, DateTime now) {
    final vote = widget.vote;
    final session = _session;
    final event = session.events.find(session.serverId, vote.eventId);
    final time = event?.startsAt ?? vote.times[vote.time!].startsAt;
    final channelId = event?.channelId ?? vote.channelId;
    const style = TextStyle(fontSize: 16);
    final when = voteTimeText(context, time, now);
    final isComing =
        event != null && !event.isCalledOff && now.isBefore(event.startsAt);
    final buttons = [
      if (isComing) ComingButton(session, event),
      if (vote.voters > 0) _votesLink(),
    ];
    return [
      _Title(event?.title ?? vote.games[vote.game!].name),
      Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (session.channelHere(channelId) == null)
            Text(when, style: style)
          else ...[
            Text('$when, in', style: style),
            VoicePlace(session, channelId, style: style),
          ],
        ],
      ),
      if (event != null && event.isCalledOff) CalledOff(session, event),
      if (buttons.isNotEmpty)
        Wrap(
          spacing: 10,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: buttons,
        ),
      _Small(_endedText(context, now)),
    ];
  }

  List<Widget> _without(BuildContext context, DateTime now) {
    final vote = widget.vote;
    final won = switch ((vote.game, vote.time)) {
      (final game?, final time?) =>
        '${_safe(vote.games[game].name)} on '
            '${voteTimeInText(context, vote.times[time].startsAt, now)} won',
      _ => null,
    };
    final needsGame =
        vote.games.length > 1 && vote.games.every((game) => game.votes == 0);
    final why = switch (vote.reason) {
      NoEventReason.tooLate when won != null =>
        '$won, but that time had passed when the votes were counted.',
      NoEventReason.tooLate =>
        'Nobody decided the tie in time, so there is no event.',
      NoEventReason.cannotPlan when won != null =>
        '$won, but the event could not be planned.',
      NoEventReason.cannotPlan => 'The event could not be planned.',
      NoEventReason.noVotes when vote.voters == 0 =>
        'Nobody voted, so there is no event.',
      NoEventReason.noVotes =>
        'Nobody chose a ${needsGame ? 'game' : 'time'}, so there is no event.',
      null => 'There is no event.',
    };
    return [
      const _Title('No game night yet'),
      _Small(why),
      if (vote.voters > 0)
        Align(alignment: AlignmentDirectional.centerStart, child: _votesLink()),
    ];
  }

  String _safe(String text) => StreamerScope.safeText(context, text);

  /// What needs no decision.
  String _settled(BuildContext context, VoteTie tie, DateTime now) => [
    if (tie.games case [final game])
      'The game is ${_safe(widget.vote.games[game].name)}.',
    if (tie.times case [final time])
      'The time is '
          '${voteTimeInText(context, widget.vote.times[time].startsAt, now)}.',
  ].join(' ');

  String _deadline(BuildContext context, VoteTie tie, DateTime now) =>
      'Without a choice by ${voteTimeInText(context, tie.until, now)}, there '
      'is no event.';

  List<Widget> _tie(BuildContext context, VoteTie tie, DateTime now) {
    final vote = widget.vote;
    final settled = _settled(context, tie, now);
    if (widget.message.authorId == _session.account.id) {
      return [
        const _Title('You decide'),
        _TieChoice(
          session: _session,
          messageId: widget.message.id,
          vote: vote,
          tie: tie,
          now: now,
        ),
        _Small(
          [
            if (settled.isNotEmpty) settled,
            _deadline(context, tie, now),
            _endedText(context, now),
          ].join(' '),
        ),
        Align(alignment: AlignmentDirectional.centerStart, child: _votesLink()),
      ];
    }
    return [
      _Title('${_session.nameOf(widget.message.authorId)} decides'),
      _Small(
        [
          if (tie.games.length > 1)
            '${allNames([for (final at in tie.games) _safe(vote.games[at].name)])} '
                'have ${votesText(vote.games[tie.games.first].votes)} each.',
          if (tie.times.length > 1)
            '${countWord(tie.times.length)} times have '
                '${votesText(vote.times[tie.times.first].votes)} each: '
                '${[for (final at in tie.times) voteTimeInText(context, vote.times[at].startsAt, now)].join('; ')}.',
          if (settled.isNotEmpty) settled,
          _deadline(context, tie, now),
        ].join(' '),
      ),
      Align(alignment: AlignmentDirectional.centerStart, child: _votesLink()),
    ];
  }

  @override
  Widget build(BuildContext context) => EventClock(
    events: _session.events,
    builder: (context, now) {
      final vote = widget.vote;
      const ended = PollSign('Game night vote. It has ended');
      return PollCard(
        children: switch (vote) {
          GameVote(state: VoteState.won, game: _?, time: _?) => [
            ended,
            ..._won(context, now),
          ],
          GameVote(state: VoteState.noEvent) => [
            ended,
            ..._without(context, now),
          ],
          GameVote(state: VoteState.tie, :final tie?) => [
            ended,
            ..._tie(context, tie, now),
          ],
          _ => _voting(context, now),
        },
      );
    },
  );
}

class _Title extends StatelessWidget {
  const _Title(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    StreamerScope.safeText(context, text),
    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
  );
}

class _Small extends StatelessWidget {
  const _Small(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(fontSize: 14, height: 1.4, color: context.palette.muted),
  );
}

class _PartTitle extends StatelessWidget {
  const _PartTitle(this.text, this.icon);

  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 2),
    child: Semantics(
      header: true,
      child: Row(
        spacing: 7,
        children: [
          Icon(icon, size: 16),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Lets whoever made the vote decide. Where only the game or only the time has a tie, one
/// press does it.
class _TieChoice extends StatefulWidget {
  const _TieChoice({
    required this.session,
    required this.messageId,
    required this.vote,
    required this.tie,
    required this.now,
  });

  final Session session;
  final String messageId;
  final GameVote vote;
  final VoteTie tie;
  final DateTime now;

  @override
  State<_TieChoice> createState() => _TieChoiceState();
}

class _TieChoiceState extends State<_TieChoice> {
  int? _game, _time;
  bool _isBusy = false;

  bool get _asksGame => widget.tie.games.length > 1;
  bool get _asksTime => widget.tie.times.length > 1;
  bool get _asksBoth => _asksGame && _asksTime;

  @override
  void didUpdateWidget(_TieChoice old) {
    super.didUpdateWidget(old);
    // The votes of a deleted account go, and then less can be tied.
    if (!widget.tie.games.contains(_game)) _game = null;
    if (!widget.tie.times.contains(_time)) _time = null;
  }

  void _pick({int? game, int? time}) {
    setState(() {
      _game = game ?? _game;
      _time = time ?? _time;
    });
    if (!_asksBoth) unawaited(_decide());
  }

  Future<void> _decide() async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _isBusy = true);
    try {
      await widget.session.decideGameVote(
        widget.messageId,
        game: _game,
        time: _time,
      );
    } on ApiException catch (error) {
      if (messenger.mounted) {
        messenger.showSnackBar(SnackBar(content: Text(error.message)));
      }
    }
    if (mounted) setState(() => _isBusy = false);
  }

  Widget _option(String text, {required bool isPicked, VoidCallback? onPick}) =>
      Semantics(
        selected: _asksBoth ? isPicked : null,
        child: OutlinedButton.icon(
          style: _asksBoth && isPicked
              ? OutlinedButton.styleFrom(
                  side: BorderSide(color: context.palette.accent, width: 2),
                )
              : null,
          onPressed: _isBusy ? null : onPick,
          icon: _asksBoth && isPicked
              ? const Icon(Icons.check, size: 18)
              : null,
          label: Text(StreamerScope.safeText(context, text)),
        ),
      );

  List<Widget> _question(
    String what,
    IconData icon,
    List<int> places,
    List<VoteOption> options,
    Widget Function(int at) option,
  ) => [
    _PartTitle(
      '${countWord(places.length)} $what have '
      '${votesText(options[places.first].votes)}. Which one?',
      icon,
    ),
    Wrap(
      spacing: 10,
      runSpacing: 8,
      children: [for (final at in places) option(at)],
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final _TieChoice(:vote, :tie) = widget;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        if (_asksGame)
          ..._question(
            'games',
            _gamesIcon,
            tie.games,
            vote.games,
            (at) => _option(
              vote.games[at].name,
              isPicked: at == _game,
              onPick: () => _pick(game: at),
            ),
          ),
        if (_asksTime)
          ..._question(
            'times',
            _timesIcon,
            tie.times,
            vote.times,
            (at) => _option(
              voteTimeText(context, vote.times[at].startsAt, widget.now),
              isPicked: at == _time,
              onPick: () => _pick(time: at),
            ),
          ),
        if (_asksBoth)
          FilledButton(
            onPressed: _isBusy || _game == null || _time == null
                ? null
                : () => unawaited(_decide()),
            child: const Text('Plan it'),
          ),
      ],
    );
  }
}

/// A vote on a game night in a list of messages, where nobody votes.
class GameVoteName extends StatelessWidget {
  const GameVoteName(this.vote, {super.key});

  final GameVote vote;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 4,
    children: [
      const PollSign('Game night vote'),
      Text(
        StreamerScope.safeText(
          context,
          vote.games.map((game) => game.name).join(', '),
        ),
        style: const TextStyle(fontSize: 16),
      ),
    ],
  );
}

/// Ends the vote of a message, if the person is sure.
Future<void> endGameVote(
  BuildContext context,
  Session session,
  String messageId,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final isSure = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('End this vote now?'),
      content: const Text(
        'The game and the time with the most votes become an event. Nobody can '
        "vote after that. It can't be undone.",
      ),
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
    await session.endGameVote(messageId);
  } on ApiException catch (error) {
    if (messenger.mounted) {
      messenger.showSnackBar(SnackBar(content: Text(error.message)));
    }
  }
}

/// Everyone who voted, under what they chose.
class _Votes extends StatefulWidget {
  const _Votes({required this.session, required this.message});

  final Session session;
  final Message message;

  @override
  State<_Votes> createState() => _VotesState();
}

class _VotesState extends State<_Votes> {
  late final Future<GameVote> _vote = widget.session.api.gameVote(
    widget.message.id,
  );

  Widget _option(String text, VoteOption option) {
    final ownId = widget.session.account.id;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Text(
          '${StreamerScope.safeText(context, text)}, ${votesText(option.votes)}',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        if (option.people.isNotEmpty)
          Text(
            [
              for (final person in option.people)
                person.id == ownId ? 'you' : person.name,
            ].join(', '),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final now = widget.session.events.now();
    return AlertDialog(
      title: const Text('Who chose what'),
      content: SizedBox(
        width: 420,
        child: FutureBuilder(
          future: _vote,
          builder: (context, found) => switch (found) {
            AsyncSnapshot(:final GameVote data) => SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 16,
                children: [
                  // A single one takes no votes.
                  if (data.games.length > 1)
                    for (final game in data.games) _option(game.name, game),
                  if (data.times.length > 1)
                    for (final time in data.times)
                      _option(voteTimeText(context, time.startsAt, now), time),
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
}
