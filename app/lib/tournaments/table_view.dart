import 'package:material_ui/material_ui.dart';

import '../permissions/parts.dart';
import '../theme/palette.dart';
import '../theme/reading.dart';
import 'match_card.dart';
import 'models.dart';
import 'tournament_parts.dart';
import 'tournament_words.dart';

enum _Part { table, next, played }

/// Everyone against everyone: who is ahead, and the matches beside it. Where there is
/// little room, one of them at a time.
class TableView extends StatefulWidget {
  const TableView({
    super.key,
    required this.words,
    required this.onOpen,
    required this.isNarrow,
  });

  final TournamentWords words;
  final void Function(TournamentMatch match) onOpen;
  final bool isNarrow;

  @override
  State<TableView> createState() => _TableViewState();
}

class _TableViewState extends State<TableView> {
  _Part _part = _Part.table;

  Tournament get _of => widget.words.of;

  /// Those that can be played now, the person's own first.
  List<TournamentMatch> get _next {
    final own = widget.words.ownId;
    final next = _of.next;
    return [
      ...next.where((match) => _of.plays(own, match)),
      ...next.where((match) => !_of.plays(own, match)),
    ];
  }

  /// The newest rounds first.
  List<TournamentMatch> get _played => [
    for (final match in _of.matches.reversed)
      if (match.result != null) match,
  ];

  String get _playedText => 'Played, ${_of.played} of ${_of.matches.length}';

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    if (widget.isNarrow) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: palette.page(),
            child: Choices(
              all: {
                _Part.table: 'Table',
                _Part.next: 'Next, ${_next.length}',
                _Part.played: 'Played, ${_of.played}',
              },
              chosen: _part,
              onChosen: (part) => setState(() => _part = part),
            ),
          ),
          Expanded(
            child: switch (_part) {
              _Part.table => ListView(
                padding: palette.page(top: 8),
                children: [_table()],
              ),
              _Part.next => _list({'Next': _next}),
              _Part.played => _list({_playedText: _played}),
            },
          ),
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Flexible(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 696),
            child: ListView(padding: palette.page(), children: [_table()]),
          ),
        ),
        SizedBox(
          width: 292,
          child: _list({
            if (_next.isNotEmpty) 'Next': _next,
            if (_played.isNotEmpty) _playedText: _played,
          }),
        ),
      ],
    );
  }

  Widget _list(Map<String, List<TournamentMatch>> parts) {
    // Up to 496 matches, so only those on screen are drawn.
    final rows = <Object>[
      for (final MapEntry(key: title, value: matches) in parts.entries) ...[
        title,
        ...matches,
      ],
    ];
    return ListView.builder(
      padding: context.palette.page(top: 8),
      itemCount: rows.length,
      itemBuilder: (context, at) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: switch (rows[at]) {
          final TournamentMatch match => MatchCard(
            words: widget.words,
            match: match,
            onOpen: () => widget.onOpen(match),
          ),
          final title => Semantics(
            header: true,
            child: Text('$title', style: context.palette.heading(16)),
          ),
        },
      ),
    );
  }

  Widget _table() {
    final palette = context.palette;
    final words = widget.words;
    final small = TextStyle(fontSize: 14, color: palette.muted);
    final numberWidth = ReadingScope.room(context, widget.isNarrow ? 48 : 58);
    // The numbers would leave no room for the name beside them.
    final isStacked = widget.isNarrow && ReadingScope.room(context, 10) > 13;
    Widget number(int count, {required bool isOwn}) => Text(
      '$count',
      textAlign: TextAlign.end,
      style: TextStyle(
        fontSize: 16,
        fontWeight: isOwn ? FontWeight.bold : null,
      ),
    );
    Widget row({
      required Widget first,
      required List<Widget> numbers,
      Color? colour,
    }) => Container(
      constraints: const BoxConstraints(minHeight: 42),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      color: colour,
      child: isStacked
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                first,
                Row(
                  children: [for (final one in numbers) Expanded(child: one)],
                ),
              ],
            )
          : Row(
              children: [
                Expanded(child: first),
                for (final one in numbers)
                  SizedBox(width: numberWidth, child: one),
              ],
            ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Each row says the numbers with their words.
        ExcludeSemantics(
          child: row(
            first: const SizedBox(),
            numbers: [
              for (final text in ['Won', 'Drawn', 'Lost'])
                Text(text, textAlign: TextAlign.end, style: small),
            ],
          ),
        ),
        for (final standing in _of.standings)
          () {
            final isOwn = _of.isIn(words.ownId, standing.entrant);
            final name = words.nameOrYou(standing.entrant);
            return Semantics(
              container: true,
              excludeSemantics: true,
              label:
                  'Place ${standing.place}, $name. ${standing.won} won, '
                  '${standing.drawn} drawn, ${standing.lost} lost',
              child: row(
                colour: isOwn ? palette.panel : null,
                first: Row(
                  spacing: 10,
                  children: [
                    SizedBox(
                      width: 26,
                      child: Text(
                        '${standing.place}',
                        textAlign: TextAlign.end,
                        style: TextStyle(fontSize: 15, color: palette.muted),
                      ),
                    ),
                    // On a phone the name needs that room.
                    if (!widget.isNarrow)
                      EntrantPicture(
                        _of.entrants[standing.entrant],
                        name: words.name(standing.entrant),
                        size: 24,
                      ),
                    Expanded(
                      child: Text(
                        name,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: isOwn ? FontWeight.bold : null,
                        ),
                      ),
                    ),
                  ],
                ),
                numbers: [
                  number(standing.won, isOwn: isOwn),
                  number(standing.drawn, isOwn: isOwn),
                  number(standing.lost, isOwn: isOwn),
                ],
              ),
            );
          }(),
        const SizedBox(height: 14),
        Muted(
          'More wins first, then more draws. ${words.hasTeams ? 'Teams' : 'People'} '
          'with the same share a place.',
        ),
      ],
    );
  }
}
