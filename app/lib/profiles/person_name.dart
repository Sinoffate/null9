import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import '../theme/person_looks.dart';
import 'person_picture.dart';

/// A name in the color of the person's role, or else with the effect that they chose, or
/// else as in [style].
///
/// It is no proof of who someone is. Where people check that, use a plain [Text].
class PersonName extends StatelessWidget {
  const PersonName(
    this.name, {
    super.key,
    required this.id,
    required this.style,
    this.roleColour,
    this.isOnList = false,
    this.semanticsLabel,
    this.maxLines,
    this.overflow,
  });

  final String name;
  final String id;
  final TextStyle style;
  final Color? roleColour;

  /// Whether it stands on the channel list, which has a background of its own.
  final bool isOnList;
  final String? semanticsLabel;
  final int? maxLines;
  final TextOverflow? overflow;

  @override
  Widget build(BuildContext context) => EffectText(
    name,
    effect: roleColour == null ? ProfileScope.effectOf(context, id) : null,
    style: roleColour == null ? style : style.copyWith(color: roleColour),
    isOnList: isOnList,
    semanticsLabel: semanticsLabel,
    maxLines: maxLines,
    overflow: overflow,
  );
}

/// A name with [effect], whoever has it.
class EffectText extends StatelessWidget {
  const EffectText(
    this.text, {
    super.key,
    required this.effect,
    required this.style,
    this.isOnList = false,
    this.semanticsLabel,
    this.maxLines,
    this.overflow,
  });

  final String text;
  final NameEffect? effect;
  final TextStyle style;
  final bool isOnList;
  final String? semanticsLabel;
  final int? maxLines;
  final TextOverflow? overflow;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final colours = switch (effect) {
      null => const <Color>[],
      final effect when isOnList => palette.effectOnList(effect),
      final effect => palette.effectOnMain(effect),
    };
    if (colours.length < 2) {
      return Text(
        text,
        semanticsLabel: semanticsLabel,
        style: style.copyWith(color: colours.firstOrNull),
        maxLines: maxLines,
        overflow: overflow,
      );
    }
    final letters = text.characters;
    // Each letter has a colour of its own, because a shader would also paint over emoji.
    return Text.rich(
      TextSpan(
        children: [
          for (final (i, letter) in letters.indexed)
            TextSpan(
              text: letter,
              style: TextStyle(
                color: Color.lerp(
                  colours.first,
                  colours.last,
                  letters.length < 2 ? 0 : i / (letters.length - 1),
                ),
              ),
            ),
        ],
      ),
      // Or a screen reader could get one letter at a time.
      semanticsLabel: semanticsLabel ?? text,
      style: style,
      maxLines: maxLines,
      overflow: overflow,
    );
  }
}
