import 'package:material_ui/material_ui.dart';

import '../../state/settings.dart';
import '../../theme/lettering.dart';
import '../../theme/half_of_day.dart';
import '../../theme/look.dart';
import '../../theme/palette.dart';
import '../../theme/people_look.dart';
import '../page_look.dart';
import '../scene_theme.dart';
import '../scene_fonts.dart';

/// Every colour of the front page, which has two editions. It has its own instead of those
/// of the theme, because the paper is the point of it.
@immutable
class Paper {
  const Paper._({
    required this.name,
    required this.sheet,
    required this.ink,
    required this.faded,
    required this.red,
  });

  static const day = Paper._(
    name: 'Morning',
    sheet: Color(0xFFECEAE6),
    ink: Color(0xFF141414),
    faded: Color(0xFF55524D),
    red: Color(0xFFB3200F),
  );
  static const night = Paper._(
    name: 'Evening',
    sheet: Color(0xFF141414),
    ink: Color(0xFFF0EFEC),
    faded: Color(0xFFB4B0A8),
    red: Color(0xFFFF7A68),
  );

  /// The edition of now, or else the one that the person chose.
  static Paper of(Settings settings) => switch (settings.followedHalf) {
    HalfOfDay.day => day,
    HalfOfDay.night => night,
    null => (settings.choice<bool>(_dayEdition) ?? false) ? day : night,
  };

  /// Chooses this edition.
  void choose(Settings settings) =>
      settings.setChoice(_dayEdition, this == day ? true : null);

  static const _dayEdition = 'front_page.day';

  /// Not red, so that "Others hear you" does not look like a problem.
  static const _onList = Color(0xFFFFC65C);

  /// Behind what is new or live, with [onStamp] on it, in both editions.
  static const stamp = Color(0xFFE4412F), onStamp = Color(0xFF160504);

  final String name;
  final Color sheet;
  final Color ink;

  /// For what matters less.
  final Color faded;

  /// For a few words on the sheet.
  final Color red;

  /// What the app's own parts on the page are drawn with. Made once, because the app's
  /// buttons fade from one theme to the next, even if both are the same.
  ThemeData themeIn(BuildContext context) {
    final theme = SceneTheme.themeIn(context, palette);
    return _themes[theme] ??= _withPeople(theme);
  }

  Palette get palette => _palettes[this] ??= Palette.of(
    Look(
      name: 'Front page',
      list: sheet,
      background: sheet,
      text: ink,
      accent: red,
      corners: Corners.square,
    ),
    listAccent: _onList,
  );

  ThemeData _withPeople(ThemeData theme) => theme.copyWith(
    extensions: [
      ...theme.extensions.values,
      PeopleLook(name: labelText(17, ink)),
    ],
  );

  static final _themes = Expando<ThemeData>();
  static final _palettes = <Paper, Palette>{};

  /// The app's own pages, in the edition that the person chose. The buttons are ink, so that
  /// red is left for warnings.
  static final pages = PageLook(
    look: (settings) {
      final paper = of(settings);
      return Look(
        name: 'Front page pages',
        // As the panel about the call: light on dark in both.
        list: paper == day ? night.sheet : const Color(0xFF242322),
        background: paper.sheet,
        text: paper.ink,
        accent: paper.ink,
        corners: Corners.square,
      );
    },
    lettering: () => Lettering(
      title: headlineText(24, day.ink),
      label: labelText(16, day.ink),
      // Without a colour, because that is another one in each edition.
      people: PeopleLook(
        name: TextStyle(
          fontFamily: labelFont.family,
          fontFamilyFallback: const [Palette.textFont],
          fontWeight: FontWeight.w600,
          fontSize: 17,
          height: 1.25,
        ),
      ),
    ),
    listAccent: _onList,
  );
}

const mastheadFont = SceneFont.masthead;
const headlineFont = SceneFont.oldStandard;
const labelFont = SceneFont.oswald;

/// For headlines. The app's letters stand in for those that the font lacks.
TextStyle headlineText(double size, Color colour) => TextStyle(
  fontFamily: headlineFont.family,
  fontFamilyFallback: const [Palette.textFont],
  fontWeight: FontWeight.w700,
  fontSize: size,
  height: 1.08,
  color: colour,
);

/// For the page's own words.
TextStyle labelText(double size, Color colour) => TextStyle(
  fontFamily: labelFont.family,
  fontFamilyFallback: const [Palette.textFont],
  fontWeight: FontWeight.w600,
  fontSize: size,
  height: 1.25,
  color: colour,
);
