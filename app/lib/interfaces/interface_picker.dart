import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../state/settings.dart';
import '../theme/palette.dart';
import '../theme/reading.dart';
import '../theme/sign_shapes.dart';
import 'app_interface.dart';
import 'page_look.dart';
import 'scene_theme.dart';

/// Cards to choose an interface from.
class InterfacePicker extends StatelessWidget {
  const InterfacePicker({super.key, required this.settings});

  final Settings settings;

  @override
  Widget build(BuildContext context) {
    final chosen = chosenInterface(settings);
    final own = ownPalette(settings);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        LayoutBuilder(
          builder: (context, box) {
            const gap = 10.0;
            // Two beside each other on a phone.
            final half = (box.maxWidth - gap) / 2;
            // Then a word with more space would be broken in two.
            final isNarrow = ReadingScope.isRoomy(context) && half < 190;
            final width = min(200.0, isNarrow ? box.maxWidth : half);
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                _Card(
                  name: 'Normal view',
                  about: 'Channels, messages and people beside each other.',
                  picture: (_) => const _NormalPicture(),
                  own: own,
                  width: width,
                  isChosen: chosen == null,
                  onTap: () => settings.interface = null,
                ),
                for (final one in offeredInterfaces(settings))
                  _Card(
                    name: one.name,
                    about: one.about,
                    picture: one.picture,
                    own: own,
                    width: width,
                    isChosen: one == chosen,
                    onTap: () => settings.interface = one.id,
                  ),
              ],
            );
          },
        ),
        Text(
          'You see all of it once you close the settings. "Normal view" at the '
          'top brings you back.',
          style: TextStyle(fontSize: 14, color: context.palette.muted),
        ),
      ],
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({
    required this.name,
    required this.about,
    required this.picture,
    required this.own,
    required this.width,
    required this.isChosen,
    required this.onTap,
  });

  final String name;
  final String about;
  final WidgetBuilder picture;
  final Palette own;
  final double width;
  final bool isChosen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      button: true,
      selected: isChosen,
      label: '$name, interface. $about',
      excludeSemantics: true,
      onTap: onTap,
      child: SizedBox(
        width: width,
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
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  height: 110,
                  width: double.infinity,
                  child: ExcludeFocus(
                    child: IgnorePointer(
                      // Some are drawn in the person's own colours.
                      child: SceneTheme(
                        palette: own,
                        child: Builder(builder: picture),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 4,
                    children: [
                      Row(
                        spacing: 6,
                        children: [
                          if (isChosen && SignShapes.hasSecondIn(context))
                            Icon(Icons.check, size: 18, color: palette.warning),
                          Expanded(
                            child: Text(
                              name,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.bold,
                                color: palette.text,
                              ),
                            ),
                          ),
                        ],
                      ),
                      Text(
                        about,
                        style: TextStyle(fontSize: 14, color: palette.muted),
                      ),
                    ],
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

/// The list of channels, and messages beside it.
class _NormalPicture extends StatelessWidget {
  const _NormalPicture();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    Widget bar(Color colour, double width) => FractionallySizedBox(
      widthFactor: width,
      child: Container(
        height: 6,
        decoration: BoxDecoration(
          color: colour,
          borderRadius: BorderRadius.circular(3),
        ),
      ),
    );
    Widget lines(Color back, Color ink, List<double> widths) => ColoredBox(
      color: back,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 9,
          children: [for (final width in widths) bar(ink, width)],
        ),
      ),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 2,
          child: lines(palette.list, palette.listMuted, [0.7, 0.9, 0.6, 0.8]),
        ),
        Expanded(
          flex: 4,
          child: lines(palette.main, palette.muted, [0.4, 0.9, 0.7, 0.3, 0.8]),
        ),
      ],
    );
  }
}
