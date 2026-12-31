import 'package:material_ui/material_ui.dart';

import '../../theme/lettering.dart';
import '../../theme/look.dart';
import '../../theme/palette.dart';
import '../page_look.dart';
import '../scene_fonts.dart';

/// Every colour and font of the campfire. They are its own and not those of the theme,
/// because a fire needs the night around it.
abstract final class CampfireLook {
  static const skyTop = Color(0xFF0D1828), skyLow = Color(0xFF4B3A5A);
  static const farHills = Color(0xFF41365C),
      hills = Color(0xFF241D36),
      trees = Color(0xFF171226),
      ground = Color(0xFF3A231F),
      branch = Color(0xFF120D18);
  static const moon = Color(0xFFFFE9BD);
  static const ink = Color(0xFFFFF3DF), gold = Color(0xFFFFC65C);
  static const glow = Color(0xFFFFB24A), glowEdge = Color(0xFFD9622B);
  static const wood = Color(0xFF7A4A2E),
      bark = Color(0xFF1D100D),
      lamp = Color(0xFF6B4A3A);
  static const flame = [
    Color(0xFFF0642F),
    Color(0xFFFFB03B),
    Color(0xFFFFF0B8),
  ];
  static const glassLit = Color(0xFFFFD674),
      glassOpen = Color(0xFFFFF3DF),
      glassDark = Color(0xFF4C3B46);
  static const face = Color(0xFF24121C), mouth = Color(0xFFFF9A7A);

  /// Behind words, so that they are as easy to read beside the fire as in the dark.
  static const plate = Color(0xE6120D18);

  /// One of these is the colour of each person's cloak.
  static const cloaks = [
    Color(0xFF7D9BD6),
    Color(0xFFD98A8A),
    Color(0xFF7FB88F),
    Color(0xFFC79BD9),
    Color(0xFFD9A860),
    Color(0xFF6FB5B8),
    Color(0xFFB9B26A),
    Color(0xFFD98AB4),
  ];

  static TextStyle get label => TextStyle(
    fontFamily: SceneFont.grandstander.family,
    fontFamilyFallback: const [Palette.textFont],
    fontVariations: const [FontVariation.weight(650)],
    height: 1.2,
    color: ink,
  );
  static TextStyle get title => TextStyle(
    fontFamily: SceneFont.grandstander.family,
    fontFamilyFallback: const [Palette.textFont],
    fontVariations: const [FontVariation.weight(800)],
    height: 1.15,
    color: ink,
  );

  /// The call, and the letters by lantern light.
  static final night = Palette.of(
    const Look(
      name: 'Campfire night',
      list: branch,
      background: Color(0xFF1C1322),
      text: ink,
      accent: gold,
    ),
  );

  /// The app's own pages.
  static final pages = PageLook(
    look: (_) => const Look(
      name: 'Campfire pages',
      list: branch,
      background: Color(0xFF1C1322),
      text: ink,
      accent: gold,
      scene: Scene.embers,
      sceneColour: glowEdge,
    ),
    lettering: () => Lettering(title: title, label: label),
  );
}
