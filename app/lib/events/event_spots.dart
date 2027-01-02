import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../permissions/parts.dart';
import '../players/player_ask.dart';
import '../players/players_card.dart' show PlayerPictures;
import '../players/spot_rows.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'event_parts.dart';
import 'planned_event.dart';

/// Who plays what at an event, and who comes without a spot.
class EventSpots extends StatefulWidget {
  const EventSpots({
    super.key,
    required this.session,
    required this.event,
    required this.spots,
    required this.isOpen,
  });

  final Session session;
  final PlannedEvent event;

  /// The ones of [event].
  final List<Spot> spots;

  /// Whether it has not started yet.
  final bool isOpen;

  @override
  State<EventSpots> createState() => _EventSpotsState();
}

class _EventSpotsState extends State<EventSpots> {
  bool _isBusy = false;
  String? _tried;
  String? _problem;

  Session get _session => widget.session;
  String get _ownId => _session.account.id;

  Future<void> _do(
    Future<void> Function(String serverId) change, {
    String? spotId,
  }) async {
    if (_isBusy) return;
    final serverId = _session.serverId!;
    setState(() {
      _isBusy = true;
      _tried = spotId;
      _problem = null;
    });
    String? problem;
    try {
      await change(serverId);
    } on ApiException catch (error) {
      await _session.events.load(serverId);
      problem = error.message;
      if (error.problem == ApiProblem.full && spotId != null) {
        final fresh = _session.events.find(serverId, widget.event.id);
        problem = tooLateText(
          fresh?.spots ?? const [],
          spotId,
          orElse: 'Someone was faster.',
        );
      }
    }
    if (!mounted) return;
    setState(() {
      _isBusy = false;
      _tried = null;
      _problem = problem;
    });
  }

  void _answer(String? spotId) => unawaited(
    _do(
      (serverId) => _session.events.answer(
        serverId,
        widget.event.id,
        isComing: true,
        spot: (spotId,),
      ),
      spotId: spotId,
    ),
  );

  void _standBy({required bool isOn, String? spotId}) => unawaited(
    _do(
      (serverId) => _session.events.standBy(
        serverId,
        widget.event.id,
        isOn: isOn,
        spotId: spotId,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final event = widget.event;
    final spots = widget.spots;
    final isOpen = widget.isOpen;
    final hasSpot = spots.any((spot) => spot.has(_ownId));
    final without = [
      for (final id in event.people)
        if (!spots.any((spot) => spot.has(id)))
          (id: id, name: _session.nameOf(id)),
    ];
    final isAny = event.standingByAny.any((one) => one.id == _ownId);
    final areFull = spots.every((spot) => spot.isFull);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        SpotRows(
          spots: spots,
          ownId: _ownId,
          isOpen: isOpen,
          tried: _tried,
          onTake: _isBusy ? null : (spot) => _answer(spot.id),
          onStandBy: _isBusy
              ? null
              : (spot) =>
                    _standBy(isOn: !spot.isAwaitedBy(_ownId), spotId: spot.id),
        ),
        if (isOpen && !hasSpot && (areFull || isAny))
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: StandByButton(
              text: 'Stand by for any spot',
              isOn: isAny,
              onPressed: _isBusy ? null : () => _standBy(isOn: !isAny),
            ),
          ),
        if (isOpen || without.isNotEmpty)
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Coming without a spot',
                    style: TextStyle(fontSize: 16),
                  ),
                  Muted(switch (without.length) {
                    0 => 'Nobody',
                    1 => '1 person',
                    final count => '$count people',
                  }),
                ],
              ),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 8,
                children: [
                  if (without.isNotEmpty)
                    PlayerPictures(
                      people: without,
                      places: without.length,
                      size: 28,
                      most: 4,
                      onPressed: null,
                    ),
                  if (isOpen) ComingButton(_session, event),
                ],
              ),
            ],
          ),
        if (isOpen && hasSpot)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: _isBusy ? null : () => _answer(null),
              child: const Text('Come without a spot'),
            ),
          ),
        if (_problem case final problem?)
          Semantics(
            liveRegion: true,
            child: Text(
              problem,
              style: TextStyle(color: context.palette.danger),
            ),
          ),
      ],
    );
  }
}
