import 'package:material_ui/material_ui.dart';

import '../permissions/parts.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'player_ask.dart';
import 'players_card.dart' show PlayerPictures;

/// Who was faster, and what is still open. [spots] are as they are now.
String tooLateText(List<Spot> spots, String spotId, {required String orElse}) {
  final spot = spots.where((one) => one.id == spotId).firstOrNull;
  if (spot == null) return orElse;
  final who = spot.people.lastOrNull;
  final open = [
    for (final one in spots)
      if (!one.isFull) one.name,
  ];
  return [
    who == null
        ? 'Someone was faster.'
        : '${who.name} took ${spot.name} a moment before you.',
    if (open case [final one])
      '$one is still open.'
    else if (open.isNotEmpty)
      '${open.join(', ')} are still open.',
  ].join(' ');
}

/// The spots of an ask or an event, each with who has it and a button.
class SpotRows extends StatelessWidget {
  const SpotRows({
    super.key,
    required this.spots,
    required this.ownId,
    required this.isOpen,
    required this.onTake,
    required this.onStandBy,
    this.onPeople,
    this.tried,
  });

  final List<Spot> spots;
  final String ownId;

  /// Whether anything can still change. Otherwise only the taken ones are there.
  final bool isOpen;

  /// Null while this person can't.
  final ValueChanged<Spot>? onTake;

  /// Says that the person stands by, or no longer.
  final ValueChanged<Spot>? onStandBy;
  final VoidCallback? onPeople;

  /// The id of the one that the server has not answered about yet.
  final String? tried;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 6,
    children: [
      for (final spot in spots)
        if (isOpen || spot.people.isNotEmpty) _row(context, spot),
    ],
  );

  Widget _row(BuildContext context, Spot spot) {
    final palette = context.palette;
    final name = StreamerScope.safeText(context, spot.name);
    final isMine = spot.has(ownId);
    final isAwaited = spot.isAwaitedBy(ownId);
    final others = spot.standingBy.length;
    final count = '${spot.people.length} of ${spot.places}';
    final detail = [
      count,
      if (isAwaited)
        others > 1 ? 'You and ${others - 1} more stand by' : 'You stand by'
      else if (others > 0)
        others == 1 ? '1 stands by' : '$others stand by',
    ].join('. ');
    final Widget? button = isMine
        ? Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              Icon(Icons.check_circle_outline, size: 18, color: palette.accent),
              Text(
                'You',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: palette.accent,
                ),
              ),
            ],
          )
        : !isOpen
        ? null
        : tried == spot.id
        ? const Muted('Trying…')
        : !spot.isFull
        ? OutlinedButton(
            onPressed: onTake == null ? null : () => onTake!(spot),
            child: Text('Take it', semanticsLabel: 'Take $name'),
          )
        : onStandBy == null
        ? null
        : StandByButton(
            text: 'Stand by',
            about: name,
            isOn: isAwaited,
            onPressed: () => onStandBy!(spot),
          );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: isMine ? palette.line : palette.panel,
        borderRadius: palette.corners,
      ),
      // Everything beside the name goes below it where there is little room.
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 6,
        children: [
          Semantics(
            label: '$name, $count, ${spot.isFull ? 'taken' : 'open'}',
            excludeSemantics: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Muted(detail),
              ],
            ),
          ),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 6,
            children: [
              PlayerPictures(
                people: spot.people,
                places: isOpen ? spot.places : spot.people.length,
                size: 28,
                most: 4,
                onPressed: onPeople,
              ),
              ?button,
            ],
          ),
        ],
      ),
    );
  }
}

/// Asks to be told when a spot opens, and takes that back.
class StandByButton extends StatelessWidget {
  const StandByButton({
    super.key,
    required this.text,
    required this.isOn,
    required this.onPressed,
    this.about,
  });

  final String text;

  /// The spot, for a screen reader.
  final String? about;
  final bool isOn;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final what = about == null ? '' : ' for $about';
    return isOn
        ? FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: palette.line,
              foregroundColor: palette.text,
            ),
            onPressed: onPressed,
            icon: const Icon(Icons.check, size: 20),
            label: Text(
              'Standing by',
              semanticsLabel: 'Standing by$what. Press to end it',
            ),
          )
        : OutlinedButton(
            onPressed: onPressed,
            child: Text(text, semanticsLabel: '$text$what'),
          );
  }
}
