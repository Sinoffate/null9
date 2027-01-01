import 'package:material_ui/material_ui.dart';

import '../call_signs/sign_parts.dart';
import '../state/settings.dart';
import '../theme/palette.dart';
import '../theme/reading.dart';
import '../theme/sign_colours.dart';
import 'closed_sign.dart';

/// Where a person picks the colours of signs, each shown on the signs themselves.
class SignColourChoice extends StatelessWidget {
  const SignColourChoice({super.key, required this.settings});

  final Settings settings;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text('Colors of signs', style: palette.heading(18)),
        ),
        const SizedBox(height: 4),
        Text(
          'For who talks, warnings and what waits for you. Your theme keeps its look, '
          'and it is not shared with one.',
          style: TextStyle(fontSize: 15, color: palette.muted),
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, box) {
            final cards = [
              for (final colours in SignColours.values)
                _SetCard(
                  colours: colours,
                  isChosen: settings.signColours == colours,
                  onTap: () => settings.signColours = colours,
                ),
            ];
            if (box.maxWidth < ReadingScope.room(context, 400)) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 10,
                children: cards,
              );
            }
            return Column(
              spacing: 10,
              children: [
                for (var i = 0; i < cards.length; i += 2)
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 10,
                      children: [
                        for (final card in cards.skip(i).take(2))
                          Expanded(child: card),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _SetCard extends StatelessWidget {
  const _SetCard({
    required this.colours,
    required this.isChosen,
    required this.onTap,
  });

  final SignColours colours;
  final bool isChosen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      button: true,
      inMutuallyExclusiveGroup: true,
      selected: isChosen,
      label: '${colours.label}. ${colours.about}',
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: palette.panel,
        shape: RoundedRectangleBorder(
          borderRadius: palette.corners,
          side: BorderSide(
            width: 2,
            color: isChosen ? palette.warning : palette.line,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Row(
                  spacing: 8,
                  children: [
                    if (isChosen)
                      Icon(Icons.check, size: 18, color: palette.warning),
                    Expanded(
                      child: Text(
                        colours.label,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
                Text(
                  colours.about,
                  style: TextStyle(fontSize: 14, color: palette.muted),
                ),
                const SizedBox(height: 4),
                _Signs(palette.withSigns(colours)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Who talks, a mute by a moderator, a break and a warning, in the colours of [palette].
class _Signs extends StatelessWidget {
  const _Signs(this.palette);

  final Palette palette;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 14,
    runSpacing: 6,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Container(
        width: 26,
        height: 26,
        decoration: BoxDecoration(
          border: Border.all(width: 3, color: palette.talkingFill),
          borderRadius: BorderRadius.circular(9),
        ),
        child: Icon(Icons.graphic_eq, size: 16, color: palette.talking),
      ),
      TakenIcon(Icons.mic_off_outlined, colour: palette.danger),
      Icon(breakIcon, size: 18, color: palette.calm),
      Icon(Icons.warning_amber_rounded, size: 18, color: palette.danger),
    ],
  );
}
