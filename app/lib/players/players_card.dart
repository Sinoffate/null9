import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../events/event_clock.dart';
import '../permissions/parts.dart';
import '../profiles/person_picture.dart';
import '../screens/menu_parts.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'change_spots.dart';
import 'player_ask.dart';
import 'players_api.dart';
import 'players_words.dart';
import 'spot_rows.dart';

/// A message that asks who is up for a game, with the buttons to be in.
class PlayersCard extends StatefulWidget {
  const PlayersCard({
    super.key,
    required this.session,
    required this.message,
    required this.ask,
    this.onJoin,
  });

  final Session session;
  final Message message;

  /// The one in [message].
  final PlayerAsk ask;

  /// Null where nobody can join a call.
  final ValueChanged<Channel>? onJoin;

  @override
  State<PlayersCard> createState() => _PlayersCardState();
}

class _PlayersCardState extends State<PlayersCard> {
  bool _isBusy = false;

  /// The spot that the person pressed, until the server answered.
  String? _tried;
  String? _problem;

  Session get _session => widget.session;
  PlayerAsk get _ask => _session.memberCount == 0
      ? widget.ask
      : widget.ask.withOnly((id) => _session.memberOf(id) != null);
  String get _ownId => _session.account.id;
  bool get _asked => widget.message.authorId == _ownId;

  Future<void> _do(
    Future<Message> Function(PlayersApi players) change, {
    String? spotId,
  }) async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _tried = spotId;
      _problem = null;
    });
    String? problem;
    try {
      await _session.withPlayers(change);
    } on ApiException catch (error) {
      problem = error.problem == ApiProblem.full
          ? await _faster(spotId)
          : error.message;
    }
    if (!mounted) return;
    setState(() {
      _isBusy = false;
      _tried = null;
      _problem = problem;
    });
  }

  /// Says who was faster, which the live updates may not have told yet.
  Future<String> _faster(String? spotId) async {
    const full = 'Someone was faster. It is full now.';
    if (spotId == null) return full;
    try {
      var fresh = _ask;
      await _session.withPlayers((_) async {
        final message = await _session.api.message(widget.message.id);
        fresh = message.players ?? fresh;
        return message;
      });
      return tooLateText(fresh.spots ?? const [], spotId, orElse: full);
    } on ApiException {
      return 'Someone was faster.';
    }
  }

  void _answer({required bool isIn, String? spotId}) => unawaited(
    _do(
      (players) =>
          players.answer(widget.message.id, isIn: isIn, spotId: spotId),
      spotId: spotId,
    ),
  );

  void _standBy({required bool isOn, String? spotId}) => unawaited(
    _do(
      (players) =>
          players.standBy(widget.message.id, isOn: isOn, spotId: spotId),
    ),
  );

  Future<void> _start() async {
    String? channelId;
    if (_ask.needsChannel) {
      channelId = await _pickChannel(context, _session);
      if (channelId == null || !mounted) return;
    }
    await _do(
      (players) => players.start(widget.message.id, channelId: channelId),
    );
  }

  Future<void> _takeBack() async {
    final others = _ask.people.length - 1;
    void take() =>
        unawaited(_do((players) => players.takeBack(widget.message.id)));
    if (others == 0) return take();
    final isSure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Take it back?'),
        content: Text(
          others == 1
              ? 'The other person who is in is told.'
              : 'The $others others who are in are told.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Keep it'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Take it back'),
          ),
        ],
      ),
    );
    if (isSure == true && mounted) take();
  }

  /// Why this person can't be in, or null.
  String? get _refusal => _session.isTimedOutAt(widget.message.channelId)
      ? "You can't be in during a timeout"
      : _ask.mayJoin
      ? null
      : 'You may not join voice channels here';

  Widget _mark(Palette palette) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 6,
    children: [
      Icon(Icons.check_circle_outline, size: 18, color: palette.accent),
      Flexible(
        child: Text(
          "You're in",
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            color: palette.accent,
          ),
        ),
      ),
    ],
  );

  /// The buttons below the people, for the state that it is in.
  List<Widget> _buttons(BuildContext context, AskState state) {
    final palette = context.palette;
    final ask = _ask;
    final isWide = defaultTargetPlatform == TargetPlatform.android;
    final hasSpots = ask.spots != null;
    Widget row(List<Widget> children, {bool isApart = false}) => Wrap(
      spacing: 10,
      runSpacing: 8,
      alignment: isApart ? WrapAlignment.spaceBetween : WrapAlignment.start,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: children,
    );
    if (state == AskState.started) {
      final channel = _session.channelHere(ask.channelId);
      if (channel == null) return const [];
      final onJoin = widget.onJoin;
      if (!ask.isMine) return [Muted('They play in ${channel.name}')];
      return [
        row([
          _mark(palette),
          if (_session.callChannel?.id == channel.id)
            const Muted('You are there')
          else if (onJoin != null)
            FilledButton.icon(
              onPressed: _session.canJoin(channel)
                  ? () => onJoin(channel)
                  : null,
              icon: const Icon(Icons.volume_up_outlined, size: 20),
              label: const Text('Join voice'),
            ),
        ], isApart: true),
      ];
    }
    if (state == AskState.ended) {
      return const [Muted('Not enough people came together')];
    }
    if (state == AskState.takenBack) return const [];
    if (_asked) {
      final count = ask.people.length;
      return [
        row([
          FilledButton(
            onPressed: _isBusy || count < 2 ? null : _start,
            child: Text(
              ask.needsChannel
                  ? 'Choose a voice channel…'
                  : count < 2
                  ? 'Start'
                  : 'Start with $count',
            ),
          ),
          if (!hasSpots)
            OutlinedButton(
              onPressed: _isBusy ? null : _takeBack,
              child: const Text('Take it back'),
            ),
        ]),
      ];
    }
    final leave = OutlinedButton(
      onPressed: _isBusy ? null : () => _answer(isIn: false),
      child: const Text("I can't make it"),
    );
    if (ask.isMine) {
      return [
        if (hasSpots)
          row([leave])
        else
          row([_mark(palette), leave], isApart: true),
      ];
    }
    final refusal = _refusal;
    if (hasSpots) {
      if (refusal != null) return [Muted(refusal)];
      final isAny = ask.standingByAny.any((one) => one.id == _ownId);
      return [
        if (ask.isFull || isAny)
          row([
            StandByButton(
              text: 'Stand by for any spot',
              isOn: isAny,
              onPressed: _isBusy ? null : () => _standBy(isOn: !isAny),
            ),
          ]),
      ];
    }
    final isShut = refusal != null || ask.isFull;
    final be = FilledButton(
      onPressed: _isBusy || isShut ? null : () => _answer(isIn: true),
      child: Text(ask.isFull ? 'Full' : "I'm in"),
    );
    return [
      if (isWide) be else row([be]),
      if (refusal != null) Muted(refusal),
    ];
  }

  Widget _menu() => MenuAnchor(
    menuChildren: [
      MenuRow(
        icon: Icons.group_outlined,
        text: 'Change the spots…',
        onPressed: () =>
            unawaited(changeSpots(context, _session, widget.message)),
      ),
      const MenuLine(),
      MenuRow(
        icon: Icons.close,
        text: 'Take it back',
        onPressed: () => unawaited(_takeBack()),
      ),
    ],
    builder: (context, menu, _) => IconButton(
      tooltip: 'More about ${StreamerScope.safeText(context, _ask.game)}',
      onPressed: () => menu.isOpen ? menu.close() : menu.open(),
      icon: const Icon(Icons.more_horiz),
    ),
  );

  @override
  Widget build(BuildContext context) => EventClock(
    events: _session.events,
    builder: (context, now) {
      final palette = context.palette;
      final ask = _ask;
      final state = ask.stateAt(now);
      final isOpen = state == AskState.open;
      final spots = ask.spots;
      final count = Text(
        '${ask.people.length} of ${ask.places}',
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
      );
      final line = Muted(
        timeLine(
          context,
          ask,
          now,
          askedAt: widget.message.createdAt,
          askedBy: _asked ? 'You' : widget.message.authorName,
          place: ask.isMine ? _session.channelHere(ask.channelId)?.name : null,
        ),
        size: 15,
      );
      return Semantics(
        container: true,
        explicitChildNodes: true,
        label: askInWords(context, widget.message, ask, now),
        child: Container(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.textScalerOf(context).scale(16) * 32.5,
          ),
          margin: const EdgeInsets.only(top: 2),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            border: Border.all(color: palette.line),
            borderRadius: palette.corners,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              Row(
                children: [
                  Expanded(
                    // The started one is read out to whoever is in.
                    child: Semantics(
                      liveRegion: state == AskState.started && ask.isMine,
                      child: PlayersName(
                        game: ask.game,
                        state: state,
                        isBold: true,
                      ),
                    ),
                  ),
                  if (_asked && isOpen && spots != null) _menu(),
                ],
              ),
              if (state == AskState.takenBack)
                line
              else if (spots != null) ...[
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 10,
                  children: [line, count],
                ),
                SpotRows(
                  spots: spots,
                  ownId: _ownId,
                  isOpen: isOpen,
                  tried: _tried,
                  onTake: _isBusy || _refusal != null
                      ? null
                      : (spot) => _answer(isIn: true, spotId: spot.id),
                  onStandBy: _isBusy || _refusal != null
                      ? null
                      : (spot) => _standBy(
                          isOn: !spot.isAwaitedBy(_ownId),
                          spotId: spot.id,
                        ),
                  onPeople: _showPeople,
                ),
              ] else ...[
                line,
                Row(
                  spacing: 10,
                  children: [
                    Expanded(
                      child: PlayerPictures(
                        people: ask.people,
                        places: state == AskState.started
                            ? ask.people.length
                            : ask.places,
                        onPressed: _showPeople,
                      ),
                    ),
                    count,
                  ],
                ),
              ],
              ..._buttons(context, state),
              if (_problem case final problem?)
                Semantics(
                  liveRegion: true,
                  child: Text(problem, style: TextStyle(color: palette.danger)),
                ),
            ],
          ),
        ),
      );
    },
  );

  void _showPeople() => unawaited(showPlayers(context, _session, _ask));
}

/// The game of a message that asks for players, also in a list of messages.
class PlayersName extends StatelessWidget {
  const PlayersName({
    super.key,
    required this.game,
    this.state,
    this.isBold = false,
  });

  final String game;

  /// Null where it does not matter.
  final AskState? state;
  final bool isBold;

  @override
  Widget build(BuildContext context) {
    final muted = context.palette.muted;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Row(
          spacing: 6,
          children: [
            Icon(playersIcon, size: 16, color: muted),
            Expanded(
              child: Text(
                stateText(state ?? AskState.open),
                style: TextStyle(fontSize: 14, color: muted),
              ),
            ),
          ],
        ),
        Text(
          StreamerScope.safeText(context, game),
          style: TextStyle(
            fontSize: isBold ? 18 : 16,
            fontWeight: isBold ? FontWeight.bold : null,
          ),
        ),
      ],
    );
  }
}

/// Who is in, and the places that are still empty. A press shows all names.
class PlayerPictures extends StatelessWidget {
  const PlayerPictures({
    super.key,
    required this.people,
    required this.places,
    required this.onPressed,
    this.size = 34,
    this.most = 8,
  });

  final List<Player> people;
  final int places;
  final VoidCallback? onPressed;
  final double size;
  final int most;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final shown = people.take(most).toList();
    final more = people.length - shown.length;
    final empty = min(places - people.length, most - shown.length);
    return Semantics(
      button: onPressed != null,
      label: people.isEmpty
          ? 'Nobody is in'
          : [for (final one in people) one.name].join(', '),
      excludeSemantics: true,
      onTap: onPressed,
      child: InkWell(
        onTap: onPressed,
        borderRadius: palette.corners,
        child: Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final one in shown)
              PersonPicture(
                id: one.id,
                name: one.name,
                size: size,
                takesFocus: false,
              ),
            for (var at = 0; at < empty; at++)
              CustomPaint(
                size: Size.square(size),
                painter: _EmptyPlace(palette.muted),
              ),
            if (more > 0) Muted('and $more more'),
          ],
        ),
      ),
    );
  }
}

/// A dashed border, for a place that nobody has.
class _EmptyPlace extends CustomPainter {
  const _EmptyPlace(this.colour);

  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = colour
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final edge = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(1),
          Radius.circular(size.width / 4),
        ),
      );
    for (final line in edge.computeMetrics()) {
      final count = max(4, (line.length / 9).round());
      final step = line.length / count;
      for (var at = 0; at < count; at++) {
        canvas.drawPath(line.extractPath(at * step, (at + 0.55) * step), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_EmptyPlace old) => old.colour != colour;
}

/// Everyone who is in, by name, and who stands by.
Future<void> showPlayers(BuildContext context, Session session, PlayerAsk ask) {
  String names(List<Player> people) => [
    for (final one in people) one.id == session.account.id ? 'you' : one.name,
  ].join(', ');
  final waiting = [
    for (final spot in ask.spots ?? const <Spot>[])
      if (spot.standingBy.isNotEmpty) '${spot.name}: ${names(spot.standingBy)}',
    if (ask.standingByAny.isNotEmpty) 'Any spot: ${names(ask.standingByAny)}',
  ];
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Who is in'),
      scrollable: true,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          if (ask.spots case final spots?)
            for (final spot in spots)
              Text(
                '${StreamerScope.safeText(context, spot.name)}: '
                '${spot.people.isEmpty ? 'nobody yet' : names(spot.people)}',
              )
          else
            for (final one in ask.people)
              Text(
                one.id == session.account.id ? '${one.name} (you)' : one.name,
              ),
          if (waiting.isNotEmpty) ...[
            const Text(
              'Standing by',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            for (final line in waiting)
              Text(StreamerScope.safeText(context, line)),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}

/// The voice channels that this person may join, to play in one.
List<Channel> channelsToPlayIn(Session session) => [
  for (final channel in session.voiceChannels)
    if (channel.may('connect')) channel,
];

Future<String?> _pickChannel(BuildContext context, Session session) =>
    showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Where do you play?'),
        children: [
          for (final channel in channelsToPlayIn(session))
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, channel.id),
              child: Text(channel.name),
            ),
        ],
      ),
    );
