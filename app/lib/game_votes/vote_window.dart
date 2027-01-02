import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../permissions/navigation.dart';
import '../permissions/parts.dart';
import '../random_id.dart';
import '../screens/call_places.dart';
import '../screens/message_tile.dart' show timeOf;
import '../screens/parts.dart';
import '../events/event_words.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'vote_draft.dart';
import 'vote_words.dart';

/// Has the person start a vote on a game night, in the text channel with [channelId] or in one
/// that they choose. Answers the message with it, or null.
Future<Message?> planGameNight(
  BuildContext context,
  Session session, {
  String? channelId,
}) => showCallWindow<Message>(
  context,
  VoteWindow(session: session, channelId: channelId),
  // That would lose sight of what was typed.
  closesBeside: false,
);

/// As [planGameNight] with a choice of the channel, and then shows the vote there.
Future<void> planGameNightSomewhere(
  BuildContext context,
  Session session,
) async {
  final open = ServerNavigation.openMessageOf(context);
  final sent = await planGameNight(context, session);
  if (sent != null) await open?.call(sent);
}

class VoteWindow extends StatefulWidget {
  const VoteWindow({super.key, required this.session, this.channelId});

  final Session session;

  /// The text channel to ask in. Null lets the person choose.
  final String? channelId;

  @override
  State<VoteWindow> createState() => _VoteWindowState();
}

/// One game as someone types it.
class _GameField {
  _GameField(String text) : text = TextEditingController(text: text);

  final TextEditingController text;
  final focus = FocusNode();

  void dispose() {
    text.dispose();
    focus.dispose();
  }
}

class _VoteWindowState extends State<VoteWindow> {
  /// As on the server.
  static const _longestGame = 100;

  late final String _serverId = _session.serverId!;
  late final VoteDraft _draft = _session.gameVoteDraft;
  late final _games = [for (final game in _draft.games) _GameField(game)];

  /// So that it is seen when a time passes while the window is open.
  late final Timer _clock;
  bool _isOnSecondStep = false;
  bool _isSending = false;
  String? _problem;

  Session get _session => widget.session;
  DateTime get _now => _session.events.now();

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(
      const Duration(seconds: 30),
      (_) => setState(() {}),
    );
  }

  @override
  void dispose() {
    _clock.cancel();
    for (final game in _games) {
      game.dispose();
    }
    super.dispose();
  }

  /// Writes everything down, so that it is still there when the window opens again.
  void _change([VoidCallback? change]) => setState(() {
    change?.call();
    _problem = null;
    _draft
      ..games = [for (final game in _games) game.text.text]
      // It is another vote than the one that may have reached the server.
      ..nonce = randomId();
  });

  void _addGame() {
    final added = _GameField('');
    _change(() => _games.add(added));
    added.focus.requestFocus();
  }

  void _removeGame(_GameField game) {
    _change(() => _games.remove(game));
    // Its field still uses it until the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => game.dispose());
  }

  /// Goes to the game after this one, and makes one if there is none.
  void _next(int at) {
    if (at + 1 < _games.length) {
      _games[at + 1].focus.requestFocus();
    } else if (_games.length < mostOptions) {
      _addGame();
    }
  }

  /// The evening after the last time, or the next one.
  DateTime _nextTime() {
    final now = _now;
    if (_draft.times.isEmpty) {
      return DateTime(now.year, now.month, now.day + 1, 20);
    }
    final last = _draft.times.reduce((a, b) => a.isAfter(b) ? a : b);
    return DateTime(
      last.year,
      last.month,
      last.day + 1,
      last.hour,
      last.minute,
    );
  }

  /// Lets the person pick a time, in place of [old] if there is one.
  Future<void> _pickTime([DateTime? old]) async {
    final now = _now;
    final first = DateTime(now.year, now.month, now.day);
    final last = DateTime(now.year, now.month, now.day + 364);
    final start = old ?? _nextTime();
    final day = await showDatePicker(
      context: context,
      initialDate: start.isBefore(first)
          ? first
          : start.isAfter(last)
          ? last
          : start,
      firstDate: first,
      lastDate: last,
      helpText: 'Day',
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(start),
      helpText: 'Starts',
    );
    if (time == null || !mounted) return;
    final picked = DateTime(
      day.year,
      day.month,
      day.day,
      time.hour,
      time.minute,
    );
    _change(
      () => _draft.times = {
        ..._draft.times.where((time) => time != old),
        picked,
      }.toList()..sort(),
    );
  }

  List<Channel> get _askable => _session.channelsForPosts;

  /// Where to ask, if that can still be done there.
  String? get _askedIn {
    if (widget.channelId case final id?) return id;
    final all = _askable;
    return (all.where((one) => one.id == _draft.askedIn).firstOrNull ??
            all.firstOrNull)
        ?.id;
  }

  /// The channel for the event: as chosen, that of the person's call, or the first one.
  String? get _place {
    final all = _session.channelsForEvents;
    Channel? find(String? id) => all.where((one) => one.id == id).firstOrNull;
    return (find(_draft.channelId) ??
            find(_session.callChannel?.id) ??
            all.firstOrNull)
        ?.id;
  }

  Future<void> _send() async {
    setState(() {
      _isSending = true;
      _problem = null;
    });
    _draft
      ..askedIn = _askedIn
      ..channelId = _place;
    try {
      final sent = await _session.startGameVote(_serverId, _draft, _now);
      if (mounted) Navigator.pop(context, sent);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _isSending = false;
        _problem = error.message;
      });
    }
  }

  void _throwAway() {
    _session.dropGameVoteDraft(_serverId);
    Navigator.pop(context);
  }

  Widget _game(int at) {
    final game = _games[at];
    return Semantics(
      key: ObjectKey(game),
      label: 'Game ${at + 1}',
      child: TextField(
        controller: game.text,
        focusNode: game.focus,
        autofocus: at == 0 && game.text.text.isEmpty,
        enabled: !_isSending,
        textCapitalization: TextCapitalization.words,
        textInputAction: TextInputAction.next,
        // Otherwise the field would also move the focus on by itself.
        onEditingComplete: () {},
        onSubmitted: (_) => _next(at),
        onChanged: (_) => _change(),
        // The server counts characters in another way than people do.
        inputFormatters: [
          TextInputFormatter.withFunction(
            (old, now) => now.text.runes.length > _longestGame ? old : now,
          ),
        ],
        decoration: InputDecoration(
          suffixIcon: _games.length > 1
              ? IconButton(
                  tooltip: 'Remove game ${at + 1}',
                  iconSize: 18,
                  icon: const Icon(Icons.close),
                  onPressed: _isSending ? null : () => _removeGame(game),
                )
              : null,
        ),
      ),
    );
  }

  Widget _time(DateTime time, DateTime now) {
    final text = voteTimeText(context, time, now);
    return Stack(
      alignment: AlignmentDirectional.centerEnd,
      children: [
        Semantics(
          button: true,
          label: 'Change $text',
          excludeSemantics: true,
          onTap: _isSending ? null : () => unawaited(_pickTime(time)),
          child: InkWell(
            borderRadius: context.palette.corners,
            onTap: _isSending ? null : () => unawaited(_pickTime(time)),
            child: InputDecorator(
              // Keeps the room of the button beside it.
              decoration: const InputDecoration(
                suffixIcon: SizedBox(width: 48),
              ),
              child: Text(text, style: const TextStyle(fontSize: 16)),
            ),
          ),
        ),
        IconButton(
          tooltip: 'Remove $text',
          iconSize: 18,
          icon: const Icon(Icons.close),
          onPressed: _isSending
              ? null
              : () => _change(
                  () => _draft.times = [
                    for (final one in _draft.times)
                      if (one != time) one,
                  ],
                ),
        ),
      ],
    );
  }

  Widget _add(String text, VoidCallback onPressed) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: OutlinedButton.icon(
      onPressed: _isSending ? null : onPressed,
      icon: const Icon(Icons.add),
      label: Text(text),
    ),
  );

  Widget _gamesPart() => _Part('Games, up to $mostOptions', [
    for (var at = 0; at < _games.length; at++) _game(at),
    if (_games.length < mostOptions) _add('Add a game', _addGame),
  ]);

  Widget _timesPart(DateTime now) => _Part('Times, up to $mostOptions', [
    for (final time in _draft.times) _time(time, now),
    if (_draft.times.length < mostOptions)
      _add('Add a time', () => unawaited(_pickTime())),
  ]);

  Widget _channels(
    String label,
    List<Channel> channels,
    String? chosen,
    ValueChanged<String?> onChanged,
  ) => _Part(label, [
    Semantics(
      label: label,
      child: DropdownButtonFormField<String>(
        key: ValueKey((label, chosen)),
        initialValue: chosen,
        isExpanded: true,
        items: [
          for (final one in channels)
            DropdownMenuItem(
              value: one.id,
              child: Text(one.name, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: _isSending ? null : (id) => _change(() => onChanged(id)),
      ),
    ),
  ], hidesLabel: true);

  Widget _placePart() => _channels(
    'Voice channel',
    _session.channelsForEvents,
    _place,
    (id) => _draft.channelId = id,
  );

  Widget _endPart(DateTime now) {
    final end = _draft.endAt(now);
    final isTooLate = _draft.isEndTooLate(now);
    final ends = _draft.endsAt(now);
    final first = _draft.firstTime;
    return _Part('The vote ends', [
      Semantics(
        label: 'The vote ends',
        child: DropdownButtonFormField<DateTime>(
          key: ValueKey((end, ends.length)),
          initialValue: end,
          isExpanded: true,
          menuMaxHeight: 320,
          items: [
            for (final one in [
              ...ends,
              // One that was chosen earlier stays, also once it is too late.
              if (end != null && !ends.contains(end)) end,
            ])
              DropdownMenuItem(
                value: one,
                child: Text(
                  '${dayText(one, now)} at ${timeOf(context, one)}',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: _isSending
              ? null
              : (end) => _change(() => _draft.chosenEnd = end),
        ),
      ),
      if (isTooLate && first != null)
        Problem(
          'The vote has to end before the first time: '
          '${voteTimeInText(context, first, now)}.',
        )
      else if (end == null && _draft.problemAt(now) == null)
        const Problem('The first time is too soon for a vote.'),
    ], hidesLabel: true);
  }

  Widget _about() => const Muted(
    'The game and the time with the most votes become an event. If there is a '
    'tie, you decide. The vote has to end before the first time.',
    size: 15,
  );

  List<Widget> _problems(DateTime now) => [
    if (_draft.problemAt(now) case final problem?) Problem(problem),
    if (_problem case final problem?) Problem(problem),
  ];

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session,
    builder: (context, _) {
      final now = _now;
      final isPhone = MediaQuery.sizeOf(context).width < phoneWidth;
      final askedIn = widget.channelId == null && _askable.isNotEmpty
          ? _channels('Ask in', _askable, _askedIn, (id) => _draft.askedIn = id)
          : null;
      final mayStart =
          !_isSending &&
          _draft.isReadyAt(now) &&
          _askedIn != null &&
          _place != null &&
          // The server on screen can change behind the window.
          _session.serverId == _serverId;
      final cancel = OutlinedButton(
        onPressed: _isSending ? null : _throwAway,
        child: const Text('Cancel'),
      );
      final start = FilledButton(
        onPressed: mayStart ? () => unawaited(_send()) : null,
        child: const Text('Start the vote'),
      );
      if (!isPhone) {
        return CallWindow(
          title: 'Plan a game night',
          width: 650,
          actions: [cancel, start],
          children: [
            _Pair(_gamesPart(), _timesPart(now)),
            _Pair(_placePart(), _endPart(now)),
            ?askedIn,
            _about(),
            ..._problems(now),
          ],
        );
      }
      // Two steps, so that everything fits above the keyboard.
      return PopScope(
        canPop: !_isOnSecondStep,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) setState(() => _isOnSecondStep = false);
        },
        child: _isOnSecondStep
            ? CallWindow(
                key: const ValueKey(2),
                title: 'Plan a game night',
                actions: [
                  OutlinedButton(
                    onPressed: _isSending
                        ? null
                        : () => setState(() => _isOnSecondStep = false),
                    child: const Text('Back'),
                  ),
                  start,
                ],
                children: [
                  _placePart(),
                  _endPart(now),
                  ?askedIn,
                  _about(),
                  ..._problems(now),
                ],
              )
            : CallWindow(
                key: const ValueKey(1),
                title: 'Plan a game night',
                actions: [
                  cancel,
                  FilledButton(
                    onPressed: _draft.hasEnough && _draft.problemAt(now) == null
                        ? () => setState(() => _isOnSecondStep = true)
                        : null,
                    child: const Text('Next'),
                  ),
                ],
                children: [_gamesPart(), _timesPart(now), ..._problems(now)],
              ),
      );
    },
  );
}

/// What belongs together, below its name.
class _Part extends StatelessWidget {
  const _Part(this.label, this.children, {this.hidesLabel = false});

  final String label;
  final List<Widget> children;

  /// Whether what is below says the name itself to a screen reader.
  final bool hidesLabel;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 8,
    children: [
      ExcludeSemantics(
        excluding: hidesLabel,
        child: Text(label, style: const TextStyle(fontSize: 15)),
      ),
      ...children,
    ],
  );
}

/// Two parts side by side, or below each other in large text.
class _Pair extends StatelessWidget {
  const _Pair(this.first, this.second);

  final Widget first;
  final Widget second;

  @override
  Widget build(BuildContext context) => hasLargeText(context)
      ? Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [first, second],
        )
      : Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 24,
          children: [
            Expanded(child: first),
            Expanded(child: second),
          ],
        );
}
