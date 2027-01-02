import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../events/event_words.dart' show dayText;
import '../permissions/parts.dart';
import '../random_id.dart';
import '../screens/call_places.dart';
import '../screens/message_tile.dart' show timeOf;
import '../screens/parts.dart';
import '../screens/temporary_channel.dart' show mayMakeTemporary;
import '../state/session.dart';
import '../state/settings.dart';
import '../state/timeline.dart';
import '../tasks/task_fields.dart' show PickChip;
import 'players_card.dart' show channelsToPlayIn;
import 'players_draft.dart';
import 'saved_spots.dart';
import 'spots_editor.dart';

const _lastPlaces = 'players.places';

/// Whether this person could ask for players in [channel].
bool mayAskForPlayers(Session session, Channel channel) =>
    session.hasPlayers &&
    (_groupForNew(session, channel) != null ||
        channelsToPlayIn(session).isNotEmpty);

/// Where a new voice channel for an ask in [channel] would go. Null if there can be none.
Group? _groupForNew(Session session, Channel channel) => session.server?.groups
    .where(
      (group) =>
          group.id == channel.groupId &&
          mayMakeTemporary(group) &&
          group.permissions.contains('connect'),
    )
    .firstOrNull;

/// Has the person ask for players in [channel]. Answers whether they did.
Future<bool> askForPlayers(
  BuildContext context,
  Session session,
  Timeline timeline,
  Channel channel,
) async {
  final isSent = await showCallWindow<bool>(
    context,
    _AskPlayers(
      session: session,
      timeline: timeline,
      channel: channel,
      settings: CallPlaces.of(context).settings,
    ),
  );
  return isSent ?? false;
}

class _AskPlayers extends StatefulWidget {
  const _AskPlayers({
    required this.session,
    required this.timeline,
    required this.channel,
    required this.settings,
  });

  final Session session;
  final Timeline timeline;
  final Channel channel;
  final Settings settings;

  @override
  State<_AskPlayers> createState() => _AskPlayersState();
}

class _AskPlayersState extends State<_AskPlayers> {
  late final PlayersDraft _draft = widget.timeline.draftPlayers;
  late final _game = TextEditingController(text: _draft.game);

  /// So that it is seen when the chosen time passes while the window is open.
  late final Timer _clock;
  bool _isSending = false;
  String? _problem;

  Session get _session => widget.session;

  @override
  void initState() {
    super.initState();
    if (_draft.game.isEmpty && _draft.spots.isEmpty) {
      _draft.places = (widget.settings.choice<int>(_lastPlaces) ?? 4).clamp(
        fewestPlayers,
        mostPlayers,
      );
    }
    _clock = Timer.periodic(
      const Duration(seconds: 30),
      (_) => setState(() {}),
    );
  }

  @override
  void dispose() {
    _clock.cancel();
    _game.dispose();
    super.dispose();
  }

  void _change(VoidCallback change) => setState(() {
    change();
    _problem = null;
    // It is another one than the one that may have reached the server.
    _draft.nonce = randomId();
  });

  Future<void> _pickTime() async {
    final now = DateTime.now();
    final old = _draft.at ?? now.add(const Duration(hours: 1));
    final last = now.add(earliestAsk);
    final day = await showDatePicker(
      context: context,
      initialDate: old.isBefore(now) ? now : old,
      firstDate: now,
      lastDate: last,
      helpText: 'Day',
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(old),
      helpText: 'Starts',
    );
    if (time == null || !mounted) return;
    _change(() {
      _draft
        ..when = AskWhen.at
        ..at = DateTime(day.year, day.month, day.day, time.hour, time.minute);
    });
  }

  String? get _timeProblem {
    if (_draft.when != AskWhen.at) return null;
    final now = DateTime.now();
    final at = _draft.at!;
    if (!at.isAfter(now)) return 'This time has passed.';
    return at.isAfter(now.add(earliestAsk))
        ? 'That is more than 7 days away. Plan an event for it.'
        : null;
  }

  Future<void> _send() async {
    setState(() {
      _isSending = true;
      _problem = null;
    });
    final places = _draft.places;
    final hasSpots = _draft.spots.isNotEmpty;
    try {
      await widget.timeline.sendPlayers();
      if (!hasSpots) widget.settings.setChoice(_lastPlaces, places);
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _isSending = false;
        _problem = error.message;
      });
    }
  }

  void _throwAway() {
    widget.timeline.draftPlayers = PlayersDraft();
    Navigator.pop(context);
  }

  Widget _labelled(String label, Widget child) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 6,
    children: [
      ExcludeSemantics(
        child: Text(label, style: const TextStyle(fontSize: 15)),
      ),
      Semantics(label: label, child: child),
    ],
  );

  Widget _howMany() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 8,
    children: [
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 10,
        children: [
          const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('How many play', style: TextStyle(fontSize: 16)),
              Muted('With you'),
            ],
          ),
          CountPicker(
            count: _draft.places,
            least: fewestPlayers,
            most: mostPlayers,
            label: 'players',
            onChanged: _isSending
                ? null
                : (count) => _change(() => _draft.places = count),
          ),
        ],
      ),
      if (_session.hasSpots)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            onPressed: _isSending
                ? null
                : () => _change(
                    () => _draft
                      ..spots = const [(id: null, name: '', places: 1)]
                      ..ownSpot = 0,
                  ),
            icon: const Icon(Icons.add, size: 20),
            label: const Text('Add spots'),
          ),
        ),
    ],
  );

  List<Widget> _spots() {
    final own = _draft.ownSpot < _draft.spots.length ? _draft.ownSpot : 0;
    _draft.ownSpot = own;
    return [
      SpotsPart(
        session: _session,
        game: _draft.game,
        spots: _draft.spots,
        most: mostPlayers,
        isEnabled: !_isSending,
        about: '${sumOf(_draft.spots)} play, with you',
        onChanged: (spots) => _change(() {
          // Stays with the same one when another goes.
          final mine = _draft.spots.elementAtOrNull(_draft.ownSpot);
          _draft.spots = spots;
          final at = mine == null ? -1 : spots.indexOf(mine);
          if (at >= 0) _draft.ownSpot = at;
        }),
        onRemove: () => _change(() => _draft.spots = const []),
      ),
      _labelled(
        'You take',
        DropdownButtonFormField<int>(
          key: ValueKey((own, _draft.spots.length)),
          initialValue: own,
          isExpanded: true,
          items: [
            for (final (at, spot) in _draft.spots.indexed)
              DropdownMenuItem(
                value: at,
                child: Text(
                  spot.name.trim().isEmpty ? 'Spot ${at + 1}' : spot.name,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: _isSending
              ? null
              : (at) => _change(() => _draft.ownSpot = at!),
        ),
      ),
    ];
  }

  Widget _when(BuildContext context) {
    final now = DateTime.now();
    final at = _draft.at;
    void Function()? choose(AskWhen when) =>
        _isSending ? null : () => _change(() => _draft.when = when);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        const Text('When', style: TextStyle(fontSize: 15)),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            PickChip(
              text: 'Now',
              isOn: _draft.when == AskWhen.now,
              onPressed: choose(AskWhen.now),
            ),
            PickChip(
              text: 'In 1 hour',
              isOn: _draft.when == AskWhen.inAnHour,
              onPressed: choose(AskWhen.inAnHour),
            ),
            PickChip(
              text: _draft.when == AskWhen.at && at != null
                  ? '${dayText(at, now)}, ${timeOf(context, at)}'
                  : 'At a time…',
              isOn: _draft.when == AskWhen.at,
              onPressed: _isSending ? null : () => unawaited(_pickTime()),
            ),
          ],
        ),
        if (_timeProblem case final problem?) Problem(problem),
      ],
    );
  }

  Widget _fields(BuildContext context) {
    final channels = channelsToPlayIn(_session);
    final group = _groupForNew(_session, widget.channel);
    var place = _draft.channelId;
    // What was chosen may be gone, and not everyone may make a new one.
    if (!channels.any((one) => one.id == place)) place = null;
    if (place == null && group == null) place = channels.firstOrNull?.id;
    _draft.channelId = place;
    final wrong = _draft.spots.isEmpty
        ? null
        : spotsProblem(_draft.spots, most: mostPlayers, least: fewestPlayers);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        _labelled(
          'Game',
          TextField(
            controller: _game,
            autofocus: true,
            enabled: !_isSending,
            inputFormatters: [longestText(longestGame)],
            textCapitalization: TextCapitalization.sentences,
            onChanged: (game) => _change(() => _draft.game = game),
          ),
        ),
        if (_draft.spots.isEmpty) _howMany() else ..._spots(),
        if (wrong != null) Problem(wrong),
        _when(context),
        _labelled(
          'Voice channel',
          DropdownButtonFormField<String?>(
            key: ValueKey('place $place'),
            initialValue: place,
            isExpanded: true,
            items: [
              if (group != null)
                const DropdownMenuItem(
                  child: Text('A new one, gone when it is empty'),
                ),
              for (final one in channels)
                DropdownMenuItem(
                  value: one.id,
                  child: Text(one.name, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: _isSending
                ? null
                : (id) => _change(() => _draft.channelId = id),
          ),
        ),
        Muted(
          [
            'Everyone who can read ${widget.channel.name} sees who is in. When '
                'it is full, they get a button to join. Nobody is put into a '
                'call.',
            // Others than those who read it here can see the group.
            if (place == null && group != null && !widget.channel.followsGroup)
              'The new voice channel is named after the game, and everyone '
                  'who can see ${group.name} sees that.',
          ].join(' '),
          size: 15,
        ),
        if (_problem case final problem?) Problem(problem),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session,
    builder: (context, _) {
      final fields = _fields(context);
      final isReady =
          !_isSending &&
          _draft.game.trim().isNotEmpty &&
          _timeProblem == null &&
          (_draft.channelId != null ||
              _groupForNew(_session, widget.channel) != null) &&
          (_draft.spots.isEmpty ||
              areNamed(_draft.spots) &&
                  spotsProblem(
                        _draft.spots,
                        most: mostPlayers,
                        least: fewestPlayers,
                      ) ==
                      null);
      return CallWindow(
        title: "Who's up for a game?",
        width: 540,
        actions: [
          OutlinedButton(
            onPressed: _isSending ? null : _throwAway,
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: isReady ? () => unawaited(_send()) : null,
            child: Text('Ask in ${widget.channel.name}'),
          ),
        ],
        children: [fields],
      );
    },
  );
}
