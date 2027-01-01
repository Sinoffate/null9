import 'package:material_ui/material_ui.dart';

import '../state/closed.dart';
import '../theme/palette.dart';
import '../theme/sign_shapes.dart';
import 'sign_ground.dart';

/// Shows with icons that someone is muted or deafened. There are none for anyone else.
/// Whoever places these also says it in words, for screen readers. [isNarrow] is for places
/// that are hardly wider than the icons, and [isOnList] for the channel list, where the
/// colours are those of [Palette.onSignGround].
List<Widget> closedSigns(
  Closed closed, {
  required bool isMutedByModerator,
  required Color colour,
  required Color moderatorColour,
  bool isNarrow = false,
  bool isOnList = false,
}) {
  final signs = [
    if (isMutedByModerator)
      ClosedSign(
        Icons.mic_off_outlined,
        'Muted by a moderator',
        colour: moderatorColour,
        isTaken: true,
        isNarrow: isNarrow,
      )
    else if (closed != Closed.nothing)
      ClosedSign(Icons.mic_off_outlined, 'Muted', colour: colour),
    if (closed == Closed.everything)
      ClosedSign(Icons.headset_off_outlined, 'Deafened', colour: colour),
  ];
  return isOnList ? [for (final sign in signs) SignGround(child: sign)] : signs;
}

class ClosedSign extends StatelessWidget {
  const ClosedSign(
    this.icon,
    this.words, {
    super.key,
    required this.colour,
    this.isTaken = false,
    this.isNarrow = false,
  });

  final IconData icon;
  final String words;
  final Color colour;

  /// Whether someone else did this to them.
  final bool isTaken;
  final bool isNarrow;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: words,
    excludeFromSemantics: true,
    child: isTaken
        ? TakenIcon(icon, colour: colour, isNarrow: isNarrow)
        : Icon(icon, size: 16, color: colour),
  );
}

/// The icon of something that a moderator took from someone. It stands on a filled ground, so
/// that nobody has to know its colour to tell it from what people do themselves.
class TakenIcon extends StatelessWidget {
  const TakenIcon(
    this.icon, {
    super.key,
    required this.colour,
    this.size = 16,
    this.isNarrow = false,
    this.semanticLabel,
  });

  final IconData icon;
  final Color colour;
  final double size;
  final bool isNarrow;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final hasGround = SignShapes.hasSecondIn(context);
    final drawn = Icon(
      icon,
      size: size,
      color: hasGround ? Palette.inkOn(colour) : colour,
      semanticLabel: semanticLabel,
    );
    if (!hasGround) return drawn;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colour,
        borderRadius: BorderRadius.circular(isNarrow ? 4 : 6),
      ),
      child: Padding(
        padding: isNarrow
            ? const EdgeInsets.all(1)
            : const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
        child: drawn,
      ),
    );
  }
}
