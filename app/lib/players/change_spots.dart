import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../screens/call_places.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import 'player_ask.dart';
import 'players_draft.dart';
import 'spots_editor.dart';

/// Has whoever asked change the spots of [message].
Future<void> changeSpots(
  BuildContext context,
  Session session,
  Message message,
) => showCallWindow<void>(
  context,
  _ChangeSpots(session: session, message: message),
  // That would lose what was typed.
  closesBeside: false,
);

class _ChangeSpots extends StatefulWidget {
  const _ChangeSpots({required this.session, required this.message});

  final Session session;
  final Message message;

  @override
  State<_ChangeSpots> createState() => _ChangeSpotsState();
}

class _ChangeSpotsState extends State<_ChangeSpots> {
  late final List<Spot> _before = widget.message.players!.spots!;
  late List<NewSpot> _spots = [
    for (final spot in _before)
      (id: spot.id, name: spot.name, places: spot.places),
  ];
  bool _isBusy = false;
  String? _problem;

  Future<void> _save() async {
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      await widget.session.withPlayers(
        (players) =>
            players.changeSpots(widget.message.id, trimmedSpots(_spots)),
      );
      if (mounted) Navigator.pop(context);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _problem = error.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final wrong = spotsProblem(_spots, most: mostPlayers, least: fewestPlayers);
    return CallWindow(
      title: 'Change the spots',
      actions: [
        OutlinedButton(
          onPressed: _isBusy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _isBusy || wrong != null || !areNamed(_spots)
              ? null
              : () => unawaited(_save()),
          child: const Text('Save'),
        ),
      ],
      children: [
        SpotsEditor(
          spots: _spots,
          most: mostPlayers,
          isEnabled: !_isBusy,
          takenBy: {for (final spot in _before) spot.id: spot.people},
          onChanged: (spots) => setState(() {
            _spots = spots;
            _problem = null;
          }),
        ),
        if (_problem ?? wrong case final problem?) Problem(problem),
      ],
    );
  }
}
