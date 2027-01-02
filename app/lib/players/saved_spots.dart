import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../permissions/parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../tasks/task_fields.dart' show PickChip;
import '../theme/palette.dart';
import 'player_ask.dart';
import 'players_draft.dart';
import 'spots_editor.dart';

const _longestName = 30;

/// Spots to fill in, with those that people saved for the game.
class SpotsPart extends StatefulWidget {
  const SpotsPart({
    super.key,
    required this.session,
    required this.game,
    required this.spots,
    required this.most,
    required this.onChanged,
    required this.onRemove,
    required this.about,
    this.takenBy = const {},
    this.isEnabled = true,
  });

  final Session session;

  /// What it is for now. Can be empty.
  final String game;
  final List<NewSpot> spots;
  final int most;
  final ValueChanged<List<NewSpot>> onChanged;

  /// Goes on without spots.
  final VoidCallback? onRemove;

  /// Such as "4 play, with you".
  final String about;
  final Map<String, List<Player>> takenBy;
  final bool isEnabled;

  @override
  State<SpotsPart> createState() => _SpotsPartState();
}

class _SpotsPartState extends State<SpotsPart> {
  late final String _serverId = widget.session.serverId!;
  List<SpotSet> _sets = const [];

  /// False for someone who may not ask for players, and until the list is here.
  bool _maySave = false;

  /// Another one shows the fields again with other spots.
  int _round = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final sets = await widget.session.api.players.spotSets(_serverId);
      if (mounted) {
        setState(() {
          _sets = sets;
          _maySave = true;
        });
      }
    } on ApiException {
      // Saved spots only spare some typing.
    }
  }

  String get _game => widget.game.trim();

  List<SpotSet> get _ofGame => [
    for (final set in _sets)
      if (set.game.toLowerCase() == _game.toLowerCase()) set,
  ];

  bool _isOn(SpotSet set) {
    final now = trimmedSpots(widget.spots);
    return now.length == set.spots.length &&
        now.indexed.every(
          (one) =>
              one.$2.name == set.spots[one.$1].name &&
              one.$2.places == set.spots[one.$1].places,
        );
  }

  void _use(SpotSet set) {
    _round++;
    widget.onChanged(set.spots);
  }

  Future<void> _save() async {
    final saved = await showDialog<SpotSet>(
      context: context,
      builder: (_) => _SaveSpots(
        session: widget.session,
        serverId: _serverId,
        game: _game,
        spots: trimmedSpots(widget.spots),
      ),
    );
    if (saved != null) await _load();
  }

  Future<void> _delete(SpotSet set) async {
    final messenger = ScaffoldMessenger.of(context);
    final isSure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete the saved spots ${set.name}?'),
        content: const Text('Nobody on this server can use them after that.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Keep them'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (isSure != true) return;
    try {
      await widget.session.api.players.deleteSet(set.id);
    } on ApiException catch (error) {
      if (messenger.mounted) {
        messenger.showSnackBar(SnackBar(content: Text(error.message)));
      }
    }
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    // Nobody loses a spot to a saved set.
    final sets = widget.takenBy.values.any((people) => people.isNotEmpty)
        ? const <SpotSet>[]
        : _ofGame;
    final canSave =
        _maySave &&
        _game.isNotEmpty &&
        areNamed(widget.spots) &&
        spotsProblem(widget.spots, most: widget.most) == null;
    return Panel(
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Spots',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                Muted(widget.about),
              ],
            ),
            if (widget.onRemove case final remove?)
              TextButton(
                onPressed: widget.isEnabled ? remove : null,
                child: const Text('Without spots'),
              ),
          ],
        ),
        if (sets.isNotEmpty) ...[
          Text('Saved for $_game', style: const TextStyle(fontSize: 15)),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final set in sets) ...[
                PickChip(
                  text: set.name,
                  isOn: _isOn(set),
                  onPressed: widget.isEnabled ? () => _use(set) : null,
                ),
                if (_isOn(set))
                  IconButton(
                    tooltip: 'Delete the saved spots ${set.name}',
                    icon: const Icon(Icons.delete_outline, size: 20),
                    onPressed: widget.isEnabled
                        ? () => unawaited(_delete(set))
                        : null,
                  ),
              ],
            ],
          ),
        ],
        SpotsEditor(
          key: ValueKey(_round),
          spots: widget.spots,
          most: widget.most,
          isEnabled: widget.isEnabled,
          takenBy: widget.takenBy,
          onChanged: widget.onChanged,
        ),
        if (_maySave)
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton(
              onPressed: widget.isEnabled && canSave
                  ? () => unawaited(_save())
                  : null,
              child: const Text('Save these spots…'),
            ),
          ),
      ],
    );
  }
}

/// A box around a part of a window.
class Panel extends StatelessWidget {
  const Panel({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(color: palette.line),
        borderRadius: palette.corners,
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: children,
        ),
      ),
    );
  }
}

class _SaveSpots extends StatefulWidget {
  const _SaveSpots({
    required this.session,
    required this.serverId,
    required this.game,
    required this.spots,
  });

  final Session session;
  final String serverId;
  final String game;
  final List<NewSpot> spots;

  @override
  State<_SaveSpots> createState() => _SaveSpotsState();
}

class _SaveSpotsState extends State<_SaveSpots> {
  final _name = TextEditingController();
  bool _isBusy = false;
  String? _problem;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  bool get _isReady => !_isBusy && _name.text.trim().isNotEmpty;

  Future<void> _save() async {
    if (!_isReady) return;
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      final saved = await widget.session.api.players.saveSet(
        widget.serverId,
        game: widget.game,
        name: _name.text.trim(),
        // A saved one is no spot of a message.
        spots: [
          for (final spot in widget.spots)
            (id: null, name: spot.name, places: spot.places),
        ],
      );
      if (mounted) Navigator.pop(context, saved);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _problem = error.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Save these spots'),
    scrollable: true,
    content: SizedBox(
      width: 420,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          TextField(
            controller: _name,
            autofocus: true,
            enabled: !_isBusy,
            inputFormatters: [longestText(_longestName)],
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Name'),
            onChanged: (_) => setState(() => _problem = null),
            onSubmitted: (_) => unawaited(_save()),
          ),
          Muted(
            'For ${widget.game}. Everyone who may ask for players on this '
            'server can use and delete it. The same name again replaces it.',
          ),
          if (_problem case final problem?) Problem(problem),
        ],
      ),
    ),
    actions: [
      OutlinedButton(
        onPressed: _isBusy ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _isReady ? () => unawaited(_save()) : null,
        child: const Text('Save'),
      ),
    ],
  );
}
