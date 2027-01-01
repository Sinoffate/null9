import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import '../theme/reading.dart';
import 'models.dart';
import 'tournament_parts.dart';
import 'tournament_words.dart';

/// The two sides of a match, below each other. A press opens it.
class MatchCard extends StatelessWidget {
  const MatchCard({
    super.key,
    required this.words,
    required this.match,
    required this.onOpen,
  });

  final TournamentWords words;
  final TournamentMatch match;
  final VoidCallback onOpen;

  /// How high one side is, with the size of text that the person chose.
  static double sideHeight(BuildContext context) =>
      ReadingScope.room(context, 15) * 1.4 + 12;

  static double heightOf(BuildContext context) => sideHeight(context) * 2 + 3;

  bool get _isNext => match.isNext && match.result == null;

  /// What a screen reader says.
  String get _spoken => [
    words.match(match),
    words.pair(match),
    if (match.result != null)
      words.result(match)
    else if (_isNext)
      'Can be played now'
    else
      'Not yet',
  ].join('. ');

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      container: true,
      button: true,
      label: _spoken,
      onTap: onOpen,
      excludeSemantics: true,
      child: Material(
        color: palette.panel,
        shape: RoundedRectangleBorder(
          borderRadius: palette.corners,
          side: _isNext
              ? BorderSide(color: palette.warning, width: 2)
              : BorderSide(color: palette.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpen,
          child: SizedBox(
            height: heightOf(context),
            child: Column(
              children: [
                Expanded(child: _side(context, 0)),
                Divider(height: 1, color: palette.line),
                Expanded(child: _side(context, 1)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _side(BuildContext context, int at) {
    final palette = context.palette;
    final side = match.bothSides[at];
    final result = match.result;
    final hasWon = result?.winner != null && result!.winner == side.entrant;
    final hasLost = result?.winner != null && !hasWon;
    final score = switch (result?.scores) {
      (final first, final second) => at == 0 ? first : second,
      null => null,
    };
    final entrant = side.entrant;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        spacing: 8,
        children: [
          if (entrant != null)
            EntrantPicture(
              words.of.entrants[entrant],
              name: words.name(entrant),
            ),
          Expanded(
            child: Text(
              words.side(side),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: entrant == null ? 14 : 15,
                fontWeight: hasWon ? FontWeight.bold : null,
                color: entrant == null || hasLost
                    ? palette.muted
                    : palette.text,
              ),
            ),
          ),
          if (hasWon) Icon(Icons.check, size: 18, color: palette.text),
          if (score != null)
            Text(
              '$score',
              style: TextStyle(
                fontSize: 15,
                fontWeight: hasWon ? FontWeight.bold : null,
                color: hasLost ? palette.muted : palette.text,
              ),
            ),
        ],
      ),
    );
  }
}
