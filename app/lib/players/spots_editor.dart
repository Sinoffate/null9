import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../free_times/free_words.dart' show namesText;
import '../permissions/parts.dart';
import '../screens/parts.dart';
import '../theme/palette.dart';
import 'player_ask.dart';
import 'players_draft.dart';

/// The server counts characters in another way than people do.
TextInputFormatter longestText(int characters) =>
    TextInputFormatter.withFunction(
      (old, now) => now.text.runes.length > characters ? old : now,
    );

/// A number between two buttons.
class CountPicker extends StatelessWidget {
  const CountPicker({
    super.key,
    required this.count,
    required this.least,
    required this.most,
    required this.label,
    required this.onChanged,
  });

  final int count, least, most;

  /// What it counts, such as "places for Healer".
  final String label;

  /// Null while nothing can change.
  final ValueChanged<int>? onChanged;

  @override
  Widget build(BuildContext context) {
    final change = onChanged;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(color: context.palette.muted),
        borderRadius: context.palette.corners,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Fewer $label',
            onPressed: change != null && count > least
                ? () => change(count - 1)
                : null,
            icon: const Icon(Icons.remove),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 28),
            child: Semantics(
              liveRegion: true,
              label: '$count $label',
              excludeSemantics: true,
              child: Text(
                '$count',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'More $label',
            onPressed: change != null && count < most
                ? () => change(count + 1)
                : null,
            icon: const Icon(Icons.add),
          ),
        ],
      ),
    );
  }
}

class _Field {
  _Field(this.spot) : text = TextEditingController(text: spot.name);

  NewSpot spot;
  final TextEditingController text;
  final focus = FocusNode();

  void dispose() {
    text.dispose();
    focus.dispose();
  }
}

/// Writes the names of spots and how many there are of each. Give it another key to show other
/// spots than it did.
class SpotsEditor extends StatefulWidget {
  const SpotsEditor({
    super.key,
    required this.spots,
    required this.most,
    required this.onChanged,
    this.takenBy = const {},
    this.isEnabled = true,
  });

  /// At the start.
  final List<NewSpot> spots;

  /// How many people fit in all of them.
  final int most;
  final ValueChanged<List<NewSpot>> onChanged;

  /// Who has a spot already, by its id. Nobody loses one.
  final Map<String, List<Player>> takenBy;
  final bool isEnabled;

  @override
  State<SpotsEditor> createState() => _SpotsEditorState();
}

class _SpotsEditorState extends State<SpotsEditor> {
  late final _fields = [for (final spot in widget.spots) _Field(spot)];

  @override
  void dispose() {
    for (final field in _fields) {
      field.dispose();
    }
    super.dispose();
  }

  void _tell() {
    setState(() {});
    widget.onChanged([for (final field in _fields) field.spot]);
  }

  void _add() {
    final added = _Field((id: null, name: '', places: 1));
    _fields.add(added);
    _tell();
    added.focus.requestFocus();
  }

  void _remove(_Field field) {
    _fields.remove(field);
    _tell();
    // Its text field still uses it until the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => field.dispose());
  }

  List<Player> _peopleOf(NewSpot spot) => widget.takenBy[spot.id] ?? const [];

  Widget _row(int at, int sum) {
    final field = _fields[at];
    final (:id, :name, :places) = field.spot;
    final people = _peopleOf(field.spot).length;
    final what = name.trim().isEmpty ? 'spot ${at + 1}' : name.trim();
    final text = Semantics(
      label: 'Name of spot ${at + 1}',
      child: TextField(
        controller: field.text,
        focusNode: field.focus,
        enabled: widget.isEnabled,
        inputFormatters: [longestText(longestSpot)],
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(hintText: 'Healer, tank, driver…'),
        onChanged: (name) {
          field.spot = (id: id, name: name, places: places);
          _tell();
        },
      ),
    );
    final buttons = Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        CountPicker(
          count: places,
          least: people == 0 ? 1 : people,
          most: places + widget.most - sum,
          label: 'places for $what',
          onChanged: widget.isEnabled
              ? (count) {
                  field.spot = (id: id, name: name, places: count);
                  _tell();
                }
              : null,
        ),
        IconButton(
          tooltip: 'Remove $what',
          onPressed: widget.isEnabled && people == 0 && _fields.length > 1
              ? () => _remove(field)
              : null,
          icon: const Icon(Icons.close, size: 20),
        ),
      ],
    );
    return KeyedSubtree(
      key: ObjectKey(field),
      child: hasLargeText(context)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 6,
              children: [text, buttons],
            )
          : Row(
              spacing: 8,
              children: [
                Expanded(child: text),
                buttons,
              ],
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sum = sumOf([for (final field in _fields) field.spot]);
    final limits = [
      for (final field in _fields)
        if (_peopleOf(field.spot) case final people
            when people.isNotEmpty && field.spot.places <= people.length)
          "${field.spot.name} can't go below ${people.length}, because "
              '${namesText([for (final one in people) one.name])} '
              '${people.length == 1 ? 'has' : 'have'} it.',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        for (var at = 0; at < _fields.length; at++) _row(at, sum),
        if (_fields.length < mostSpotKinds)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              onPressed: widget.isEnabled && sum < widget.most ? _add : null,
              icon: const Icon(Icons.add),
              label: const Text('Add a spot'),
            ),
          ),
        if (limits.isNotEmpty) Muted(limits.join(' ')),
      ],
    );
  }
}
