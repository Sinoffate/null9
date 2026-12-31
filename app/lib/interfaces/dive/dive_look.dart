import 'package:material_ui/material_ui.dart';

import '../../theme/lettering.dart';
import '../../theme/look.dart';
import '../../theme/palette.dart';
import '../page_look.dart';
import '../scene_fonts.dart';

/// Every colour and font of the dive. They are its own and not those of the theme, because
/// the sea is the point of it.
abstract final class DiveLook {
  static const duskTop = Color(0xFF4A2A63),
      duskLow = Color(0xFFB4506A),
      horizon = Color(0xFFFF9A6B);

  /// The water from the surface to the bottom.
  static const water = [
    Color(0xFF0B6373),
    Color(0xFF0A5069),
    Color(0xFF0A4260),
    Color(0xFF0A2438),
  ];
  static const ink = Color(0xFFFFFFFF);
  static const yellow = Color(0xFFFFE14A),
      brass = Color(0xFFC79A1C),
      night = Color(0xFF06141F);
  static const coral = Color(0xFFFF7F8F), sponge = Color(0xFFFFB14A);
  static const wood = Color(0xFF53372F), plank = Color(0xFF7A5442);
  static const glow = Color(0xFF7FF0D8), rock = Color(0xFF050F18);
  static const freshGlass = Color(0xFF7DFF9A), oldGlass = Color(0xFF4F9C8C);
  static const tag = Color(0xFF3A2350);

  /// One of these is the colour of each person's fish.
  static const fish = [
    Color(0xFFFF9B7D),
    Color(0xFFFFAAC8),
    Color(0xFF9CC4FF),
    Color(0xFFCBE07A),
    Color(0xFFE3B1F7),
    Color(0xFFF5D062),
    Color(0xFF86E0D2),
    Color(0xFFFFB45C),
    Color(0xFFF07F96),
    Color(0xFF9FE0A0),
    Color(0xFFB9A8FF),
  ];

  static TextStyle get label => TextStyle(
    fontFamily: SceneFont.baloo2.family,
    fontFamilyFallback: const [Palette.textFont],
    fontVariations: const [FontVariation.weight(700)],
    height: 1.15,
    color: ink,
  );
  static TextStyle get title => TextStyle(
    fontFamily: SceneFont.baloo2.family,
    fontFamilyFallback: const [Palette.textFont],
    fontVariations: const [FontVariation.weight(800)],
    height: 1.1,
    color: ink,
  );

  /// The boat's own panel, and what stands in the water.
  static final hull = Palette.of(
    const Look(
      name: 'Dive hull',
      list: Color(0xFF0E3A52),
      background: Color(0xFF0A2438),
      text: ink,
      accent: yellow,
    ),
  );

  /// The letter from a bottle.
  static final letter = Palette.of(
    const Look(
      name: 'Dive letter',
      list: Color(0xFF3A2350),
      background: Color(0xFFFFF3D6),
      text: Color(0xFF2A2016),
      accent: Color(0xFF8A4B00),
    ),
  );

  /// The app's own pages.
  static final pages = PageLook(
    look: (_) => const Look(
      name: 'Dive pages',
      list: Color(0xFF0E3A52),
      background: Color(0xFF0A2438),
      text: ink,
      accent: yellow,
      scene: Scene.waves,
      sceneColour: Color(0xFF1C8FA0),
    ),
    lettering: () => Lettering(title: title, label: label),
  );
}
