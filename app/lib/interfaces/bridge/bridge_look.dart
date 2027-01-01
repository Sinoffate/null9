import 'package:material_ui/material_ui.dart';

import '../../theme/lettering.dart';
import '../../theme/look.dart';
import '../../theme/palette.dart';
import '../page_look.dart';
import '../scene_fonts.dart';

/// Every colour and font of the starship bridge. They are its own and not those of the theme.
abstract final class BridgeLook {
  static const ink = Color(0xFFFFF6E4), night = Color(0xFF0B0A1C);
  static const wall = Color(0xFF2C2952),
      wallLow = Color(0xFF1D1B3A),
      panel = Color(0xFF373364),
      seam = Color(0xFF17152F),
      floor = Color(0xFF131228);
  static const space = Color(0xFF080818), cream = Color(0xFFE9DCC0);
  static const mint = Color(0xFF7CE0C3),
      coral = Color(0xFFFF7A66),
      amber = Color(0xFFFFC65A);
  static const planet = Color(0xFFB1557A), planetLow = Color(0xFF4A2B62);
  static const desk = Color(0xFF4A4580), deskTop = Color(0xFF7770B8);
  static const deck = Color(0xFF211F42), myDeck = Color(0xFF17423F);

  /// One of these is the colour of each person's crew member.
  static const crew = [
    Color(0xFFFF9B7D),
    Color(0xFF8FC7FF),
    Color(0xFFC6E07A),
    Color(0xFFE6B4F5),
    Color(0xFFF7CF63),
    Color(0xFF7FE0CF),
    Color(0xFFFFA9C6),
    Color(0xFFB7B0FF),
    Color(0xFFF08C5A),
    Color(0xFF9EE3A2),
    Color(0xFFE8D7B4),
  ];

  static TextStyle get label => TextStyle(
    fontFamily: SceneFont.chakraPetch.family,
    fontFamilyFallback: const [Palette.textFont],
    height: 1.2,
    color: ink,
  );

  /// The hull, with the panel about the call.
  static final hull = Palette.of(
    const Look(
      name: 'Bridge hull',
      list: Color(0xFF211F42),
      background: Color(0xFF17162E),
      text: ink,
      accent: mint,
    ),
  );

  /// The screen with the messages.
  static final log = Palette.of(
    const Look(
      name: 'Bridge log',
      list: Color(0xFF123A40),
      background: Color(0xFF0D272D),
      text: Color(0xFFE6F7F0),
      accent: amber,
    ),
  );

  /// The app's own pages.
  static final pages = PageLook(
    look: (_) => const Look(
      name: 'Bridge pages',
      list: Color(0xFF211F42),
      background: Color(0xFF17162E),
      text: ink,
      accent: mint,
      scene: Scene.stars,
      sceneColour: Color(0xFF7770B8),
    ),
    lettering: () => Lettering(title: label, label: label),
  );
}
