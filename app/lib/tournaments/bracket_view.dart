import 'dart:ui';

import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import 'match_card.dart';
import 'models.dart';
import 'tournament_parts.dart';
import 'tournament_words.dart';

const _cardWidth = 236.0;
const _columnGap = 68.0;
const _rowGap = 40.0;

/// Where one match or skipped match of a bracket stands. The first round fills the height,
/// and each later match stands in the middle of the two before it.
@visibleForTesting
Rect placeInBracket(int round, int place, {required double height}) {
  final slot = (height + _rowGap) * (1 << round);
  return Rect.fromLTWH(
    round * (_cardWidth + _columnGap),
    slot * (place + 0.5) - height / 2,
    _cardWidth,
    height,
  );
}

/// A whole bracket. Moves by dragging and scrolling where it is too large.
class BracketView extends StatefulWidget {
  const BracketView({super.key, required this.words, required this.onOpen});

  final TournamentWords words;
  final void Function(TournamentMatch match) onOpen;

  @override
  State<BracketView> createState() => _BracketViewState();
}

class _BracketViewState extends State<BracketView> {
  final _across = ScrollController();
  final _down = ScrollController();

  Tournament get _of => widget.words.of;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _showNext();
    });
  }

  @override
  void dispose() {
    _across.dispose();
    _down.dispose();
    super.dispose();
  }

  /// Brings the person's own match into view, or the next one.
  void _showNext() {
    final match = widget.words.ownNext ?? _of.next.firstOrNull;
    if (match == null) return;
    final place = placeInBracket(
      match.round,
      match.place,
      height: MatchCard.heightOf(context),
    );
    void centre(ScrollController controller, double at) {
      final position = controller.position;
      controller.jumpTo(
        (at - position.viewportDimension / 2).clamp(
          0,
          position.maxScrollExtent,
        ),
      );
    }

    centre(_across, place.center.dx);
    centre(_down, place.center.dy);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final words = widget.words;
    final height = MatchCard.heightOf(context);
    final rounds = _of.rounds;
    final width = rounds * (_cardWidth + _columnGap) - _columnGap;
    final skips = _of.skips;
    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context)
          .copyWith(dragDevices: PointerDeviceKind.values.toSet()),
      child: Scrollbar(
        controller: _across,
        child: SingleChildScrollView(
          controller: _across,
          scrollDirection: Axis.horizontal,
          padding: palette.page(),
          child: SizedBox(
            width: width,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                Row(
                  children: [
                    for (var round = 0; round < rounds; round++)
                      SizedBox(
                        width: round == rounds - 1
                            ? _cardWidth
                            : _cardWidth + _columnGap,
                        // Each match says its round.
                        child: ExcludeSemantics(
                          child: Text(
                            words.round(round),
                            style: palette.heading(15),
                          ),
                        ),
                      ),
                  ],
                ),
                Expanded(
                  child: SingleChildScrollView(
                    controller: _down,
                    child: SizedBox(
                      height: (height + _rowGap) * (1 << (rounds - 1)),
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: CustomPaint(
                              painter: _Lines(_of, height, palette.line),
                            ),
                          ),
                          for (final skip in skips)
                            Positioned.fromRect(
                              rect: placeInBracket(
                                0,
                                skip.place,
                                height: height,
                              ),
                              child: Semantics(
                                sortKey: OrdinalSortKey(
                                  skip.place - mostEntrants.toDouble(),
                                ),
                                child: _SkipCard(
                                  entrant: _of.entrants[skip.entrant],
                                  name: words.name(skip.entrant),
                                ),
                              ),
                            ),
                          for (final match in _of.matches)
                            Positioned.fromRect(
                              rect: placeInBracket(
                                match.round,
                                match.place,
                                height: height,
                              ),
                              child: Semantics(
                                sortKey: OrdinalSortKey(
                                  match.number.toDouble(),
                                ),
                                child: MatchCard(
                                  words: words,
                                  match: match,
                                  onOpen: () => widget.onOpen(match),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SkipCard extends StatelessWidget {
  const _SkipCard({required this.entrant, required this.name});

  final Entrant entrant;
  final String name;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        border: Border.all(color: palette.line),
        borderRadius: palette.corners,
      ),
      child: Row(
        spacing: 8,
        children: [
          EntrantPicture(entrant, name: name),
          Expanded(
            child: Text(
              '$name skips this round',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14, color: palette.muted),
            ),
          ),
        ],
      ),
    );
  }
}

/// From each match to the one that its winner goes on to.
class _Lines extends CustomPainter {
  const _Lines(this.of, this.height, this.colour);

  final Tournament of;
  final double height;
  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = colour
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    void join(int round, int place) {
      if (round == of.rounds - 1) return;
      final from = placeInBracket(round, place, height: height).centerRight;
      final to = placeInBracket(
        round + 1,
        place ~/ 2,
        height: height,
      ).centerLeft;
      final middle = (from.dx + to.dx) / 2;
      canvas.drawPath(
        Path()
          ..moveTo(from.dx, from.dy)
          ..lineTo(middle, from.dy)
          ..lineTo(middle, to.dy)
          ..lineTo(to.dx, to.dy),
        paint,
      );
    }

    for (final skip in of.skips) {
      join(0, skip.place);
    }
    for (final match in of.matches) {
      join(match.round, match.place);
    }
  }

  @override
  bool shouldRepaint(_Lines old) =>
      old.of != of || old.height != height || old.colour != colour;
}

/// A bracket on a phone, one round at a time.
class RoundsView extends StatefulWidget {
  const RoundsView({super.key, required this.words, required this.onOpen});

  final TournamentWords words;
  final void Function(TournamentMatch match) onOpen;

  @override
  State<RoundsView> createState() => _RoundsViewState();
}

class _RoundsViewState extends State<RoundsView> {
  Tournament get _of => widget.words.of;

  late int _round =
      (widget.words.ownNext ?? _of.next.firstOrNull ?? _of.matches.last).round;
  late final _pages = PageController(initialPage: _round);

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _go(int round) {
    setState(() => _round = round);
    _pages.jumpToPage(round);
  }

  /// Such as "The winner plays in the semifinals".
  String _then(int round) {
    final next = widget.words.round(round + 1);
    return 'The winner plays in the '
        '${next[0].toLowerCase()}${next.substring(1)}';
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final words = widget.words;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: palette.page(),
          child: Choices(
            all: {
              for (var round = 0; round < _of.rounds; round++)
                round: words.shortRound(round),
            },
            chosen: _round,
            onChosen: _go,
          ),
        ),
        Expanded(
          child: PageView.builder(
            controller: _pages,
            itemCount: _of.rounds,
            onPageChanged: (round) => setState(() => _round = round),
            itemBuilder: (context, round) => ListView(
              padding: palette.page(top: 8),
              children: [
                Semantics(
                  header: true,
                  child: Text(words.round(round), style: palette.heading(16)),
                ),
                const SizedBox(height: 10),
                if (round == 0)
                  for (final skip in _of.skips) ...[
                    ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: _SkipCard(
                        entrant: _of.entrants[skip.entrant],
                        name: words.name(skip.entrant),
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],
                for (final match in _of.inRound(round)) ...[
                  MatchCard(
                    words: words,
                    match: match,
                    onOpen: () => widget.onOpen(match),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 6, bottom: 14),
                    child: round == _of.rounds - 1
                        ? null
                        : Text(
                            _then(round),
                            style: TextStyle(
                              fontSize: 14,
                              color: palette.muted,
                            ),
                          ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}
