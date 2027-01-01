import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../state/settings.dart';
import '../theme/palette.dart';
import '../theme/reading.dart';
import 'segments.dart';
import 'sign_colour_choice.dart';

/// Where a person chooses the space and the font that are easier for them to read. It says
/// nothing about why somebody would want it, and promises nothing.
class EasierReading extends StatefulWidget {
  const EasierReading({super.key, required this.settings});

  final Settings settings;

  @override
  State<EasierReading> createState() => _EasierReadingState();
}

class _EasierReadingState extends State<EasierReading> {
  static const _spaces = {
    TextSpace.normal: 'Normal',
    TextSpace.wide: 'Wide',
    TextSpace.wider: 'Wider',
    TextSpace.widest: 'Widest',
  };

  Reading get _reading => widget.settings.reading;

  @override
  void initState() {
    super.initState();
    // Its name is written in it.
    unawaited(Reading.loadFont());
  }

  void _change({TextSpace? space, bool? hasFont, bool? isWholeApp}) =>
      widget.settings.reading = Reading(
        space: space ?? _reading.space,
        hasFont: hasFont ?? _reading.hasFont,
        isWholeApp: isWholeApp ?? _reading.isWholeApp,
      );

  Widget _label(String text) => Padding(
    padding: const EdgeInsets.only(top: 16, bottom: 6),
    child: Text(text, style: const TextStyle(fontSize: 15)),
  );

  Widget _space() => Semantics(
    container: true,
    explicitChildNodes: true,
    label: 'Space between letters, words and lines',
    child: Segments(
      value: _reading.space,
      choices: _spaces,
      onChanged: (space) => _change(space: space),
      fills: true,
    ),
  );

  Widget _fonts() => LayoutBuilder(
    builder: (context, box) {
      final cards = [
        _FontCard(
          name: 'Atkinson Hyperlegible',
          about: 'The normal one. Similar letters look different.',
          font: Palette.textFont,
          isChosen: !_reading.hasFont,
          onTap: () => _change(hasFont: false),
        ),
        _FontCard(
          name: Reading.font,
          about: 'Letters are heavier at the bottom. Some people like it.',
          font: Reading.font,
          isChosen: _reading.hasFont,
          onTap: () => _change(hasFont: true),
        ),
      ];
      if (box.maxWidth < ReadingScope.room(context, 400)) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: cards,
        );
      }
      return IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [for (final card in cards) Expanded(child: card)],
        ),
      );
    },
  );

  Widget _places() {
    Widget place(String name, String about, {required bool isWholeApp}) =>
        RadioListTile<bool>(
          value: isWholeApp,
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: Text(name, style: const TextStyle(fontSize: 16)),
          subtitle: Text(
            about,
            style: TextStyle(fontSize: 14, color: context.palette.muted),
          ),
        );
    return RadioGroup<bool>(
      groupValue: _reading.isWholeApp,
      onChanged: (isWholeApp) => _change(isWholeApp: isWholeApp),
      child: Column(
        children: [
          place(
            'Messages only',
            'Also the box where you type',
            isWholeApp: false,
          ),
          place(
            'The whole app',
            'Buttons, lists and settings too. Fewer channels fit on the screen',
            isWholeApp: true,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text('Easier reading', style: palette.heading(18)),
        ),
        const SizedBox(height: 4),
        Text(
          'Try what reads best for you. A theme never changes this, and it is not '
          'shared with one.',
          style: TextStyle(fontSize: 15, color: palette.muted),
        ),
        _label('Space between letters, words and lines'),
        _space(),
        _label('Font'),
        _fonts(),
        _label('Where'),
        _places(),
        if (_reading != Reading.normal)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(
                onPressed: () => widget.settings.reading = Reading.normal,
                child: const Text('Back to normal'),
              ),
            ),
          ),
        const Divider(height: 32),
        SignColourChoice(settings: widget.settings),
        const Divider(height: 32),
      ],
    );
  }
}

/// A font to choose, with its name written in it.
class _FontCard extends StatelessWidget {
  const _FontCard({
    required this.name,
    required this.about,
    required this.font,
    required this.isChosen,
    required this.onTap,
  });

  final String name;
  final String about;
  final String font;
  final bool isChosen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      button: true,
      inMutuallyExclusiveGroup: true,
      selected: isChosen,
      label: '$name, font. $about',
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
                      // One long word can't go on in the next line.
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(
                          name,
                          style: TextStyle(
                            fontSize: 18,
                            height: 1.4,
                            fontFamily: font,
                            fontFamilyFallback: const [Palette.textFont],
                            color: palette.text,
                          ),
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
        ),
      ),
    );
  }
}
