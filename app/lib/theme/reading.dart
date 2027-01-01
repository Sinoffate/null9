import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'palette.dart';

/// How much more space there is in text, in parts of the size of its letters. [lines] is from
/// one line to the next, and messages always have that of the widest.
///
/// The widest is what the web's accessibility rules ask a page to bear.
enum TextSpace {
  normal(letters: 0, words: 0, lines: 1.4),
  wide(letters: 0.04, words: 0.05, lines: 1.4),
  wider(letters: 0.08, words: 0.11, lines: 1.45),
  widest(letters: 0.12, words: 0.16, lines: Reading.messageLines);

  const TextSpace({
    required this.letters,
    required this.words,
    required this.lines,
  });

  final double letters, words;

  /// Without more space, only the font of the whole app needs it.
  final double lines;
}

/// What a person chose to read more easily. It is theirs and not a part of a theme, so
/// nothing that is shared or that changes a theme touches it.
@immutable
class Reading {
  const Reading({
    this.space = TextSpace.normal,
    this.hasFont = false,
    this.isWholeApp = false,
  });

  static const normal = Reading();

  /// Its licence reserves this name for the unchanged files.
  static const font = 'OpenDyslexic';

  /// From one line of a message to the next, in sizes of a letter.
  static const messageLines = 1.5;

  final TextSpace space;

  /// Whether text has [font].
  final bool hasFont;

  /// Whether this counts for everything, and not only for messages.
  final bool isWholeApp;

  /// The font of everything but code. Null for the usual ones.
  String? get appFont => isWholeApp && hasFont ? font : null;

  static bool _isAsked = false;

  /// Reads [font], unless that was asked before. It costs nobody else any memory.
  static Future<void> loadFont() async {
    if (_isAsked) return;
    _isAsked = true;
    try {
      final loader = FontLoader(font);
      for (final weight in ['Regular', 'Bold']) {
        loader.addFont(rootBundle.load('fonts/$font-$weight.otf'));
      }
      await loader.load();
    } on Object catch (error) {
      // The app's own font stands in for it.
      debugPrint('No font $font: $error');
    }
  }

  @override
  bool operator ==(Object other) =>
      other is Reading &&
      other.space == space &&
      other.hasFont == hasFont &&
      other.isWholeApp == isWholeApp;

  @override
  int get hashCode => Object.hash(space, hasFont, isWholeApp);
}

/// Gives [child] the space that a person chose, and tells messages in it about the rest. The
/// font of the whole app comes from [Palette.withFont].
class ReadingScope extends StatelessWidget {
  const ReadingScope({super.key, required this.reading, required this.child});

  final Reading reading;
  final Widget child;

  static Reading of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Scope>()?.reading ??
      Reading.normal;

  /// The size of messages and of most other text.
  static const _size = 16.0;

  /// What messages have in place of the usual style, both to read and to write. Null if that
  /// is nothing.
  static TextStyle? messageStyle(BuildContext context) {
    final Reading(:space, :hasFont) = of(context);
    if (space == TextSpace.normal && !hasFont) return null;
    final size = MediaQuery.textScalerOf(context).scale(_size);
    return TextStyle(
      fontFamily: hasFont ? Reading.font : null,
      fontFamilyFallback: hasFont ? const [Palette.textFont] : null,
      height: Reading.messageLines,
      letterSpacing: size * space.letters,
      wordSpacing: size * space.words,
    );
  }

  /// [style] with the space that a [Text] here would have, for one that is measured or
  /// drawn without a widget.
  static TextStyle spaced(BuildContext context, TextStyle style) => style.merge(
    TextStyle(
      height: MediaQuery.maybeLineHeightScaleFactorOverrideOf(context),
      letterSpacing: MediaQuery.maybeLetterSpacingOverrideOf(context),
      wordSpacing: MediaQuery.maybeWordSpacingOverrideOf(context),
    ),
  );

  /// Whether the whole app has more space in text, so that less fits than usual.
  static bool isRoomy(BuildContext context) =>
      MediaQuery.maybeLineHeightScaleFactorOverrideOf(context) != null;

  /// How much room text of [size] needs here, for a part whose own size depends on it. It is
  /// the scaled size, and more where the whole app has more space in text.
  static double room(BuildContext context, [double size = 1]) {
    final scaled = MediaQuery.textScalerOf(context).scale(size);
    if (!isRoomy(context)) return scaled;
    final Reading(:appFont, :space) = of(context);
    // Most lines have 1.2 times the size without it. The font is wide in any case.
    final lines = appFont == null ? space.lines : Reading.messageLines;
    return scaled * lines / 1.2;
  }

  /// How wide the list of channels is. With the widest space, most names would be cut.
  static double listWidth(BuildContext context) {
    final Reading(:space, :isWholeApp) = of(context);
    final usual = context.palette.listWidth;
    return isWholeApp && space == TextSpace.widest ? max(320, usual) : usual;
  }

  /// For a part that gives each of its words the style it needs, such as [messageStyle].
  static Widget styledInside({required Widget child}) => Builder(
    builder: (context) => !isRoomy(context)
        ? child
        : MediaQuery.applyTextStyleOverrides(
            lineHeightScaleFactorOverride: null,
            letterSpacingOverride: null,
            wordSpacingOverride: null,
            paragraphSpacingOverride: null,
            child: child,
          ),
  );

  /// Keeps a button beside other words from taking more than half of a phone, where the
  /// whole app has more space in text.
  static Widget halfWidth(BuildContext context, {required Widget child}) =>
      ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: isRoomy(context)
              ? MediaQuery.sizeOf(context).width / 2
              : double.infinity,
        ),
        child: child,
      );

  /// For words painted on something of a fixed size, that are said elsewhere too. They keep
  /// the font, without more space.
  static Widget fixed({required Widget child}) => Builder(
    builder: (context) => !isRoomy(context)
        ? child
        : MediaQuery.applyTextStyleOverrides(
            lineHeightScaleFactorOverride: 1.05,
            letterSpacingOverride: null,
            wordSpacingOverride: null,
            paragraphSpacingOverride: null,
            child: child,
          ),
  );

  @override
  Widget build(BuildContext context) {
    final space = reading.isWholeApp ? reading.space : TextSpace.normal;
    final hasSpace = space != TextSpace.normal;
    // The lines of the reading font would be 1.8 times its size without a word about them.
    final isUsual = !hasSpace && reading.appFont == null;
    // Flutter takes one number for text of every size. With that of a message, smaller text
    // gets a little more than its share, and headings get less.
    final size = MediaQuery.textScalerOf(context).scale(_size);
    return _Scope(
      reading: reading,
      child: MediaQuery.applyTextStyleOverrides(
        lineHeightScaleFactorOverride: isUsual ? null : space.lines,
        letterSpacingOverride: hasSpace ? size * space.letters : null,
        wordSpacingOverride: hasSpace ? size * space.words : null,
        paragraphSpacingOverride: null,
        child: DefaultTextHeightBehavior(
          // Keeps a word in the middle of its button.
          textHeightBehavior: TextHeightBehavior(
            leadingDistribution: isUsual
                ? TextLeadingDistribution.proportional
                : TextLeadingDistribution.even,
          ),
          child: child,
        ),
      ),
    );
  }
}

class _Scope extends InheritedWidget {
  const _Scope({required this.reading, required super.child});

  final Reading reading;

  @override
  bool updateShouldNotify(_Scope old) => old.reading != reading;
}
