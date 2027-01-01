import 'package:flutter/widgets.dart';

import '../../theme/lettering.dart';
import '../../theme/look.dart';
import '../../theme/palette.dart';
import '../../theme/sign_colours.dart';
import '../page_look.dart';

/// Every colour of the role-playing game. It has its own instead of those of the theme,
/// because the scene is the point of it.
abstract final class GameColours {
  static const night = Color(0xFF0A0614);
  static const window = Color(0xFF1C1233);
  static const frame = Color(0xFFF7F1E1);
  static const innerFrame = Color(0xFF5B4590);
  static const text = Color(0xFFF7F1E1);
  static const muted = Color(0xFFC9B8EE);
  static const gold = Color(0xFFFFD84D);
  static const danger = Color(0xFFFF9C8F);

  /// For a sign that warns or says who records, which follows what the person picked.
  static Color warningIn(BuildContext context) =>
      context.palette.signs == SignColours.theme
      ? danger
      : context.palette.danger;

  /// The strength of the monster, and how loud someone is.
  static const foeBar = Color(0xFFFF6B5E);
  static const volumeBar = Color(0xFF6FD98A);

  /// What the app's own parts inside the game are drawn with.
  static final palette = Palette.of(
    const Look(
      name: 'Role-playing game',
      list: window,
      background: window,
      text: text,
      accent: gold,
      corners: Corners.square,
    ),
  );

  // The scene, from the sky down.
  static const sky = Color(0xFF2B3F73);
  static const highClouds = Color(0xFF4B5C96);
  static const lowClouds = Color(0xFF8A6FA6);
  static const dusk = Color(0xFFD98A8F);
  static const mountains = Color(0xFF3C2F63);
  static const snow = Color(0xFFF7F1E1);
  static const meadow = Color(0xFF2F6B52);
  static const grass = Color(0xFF4F9A63);
  static const shadow = Color(0xFF214C3D);

  /// Clothes of the party, each with a dark text on it nowhere, so any will do.
  static const clothes = [
    Color(0xFF86E0D2),
    Color(0xFFFF9B7D),
    Color(0xFFFFAAC8),
    Color(0xFF9CC4FF),
    Color(0xFFCBE07A),
    Color(0xFFE3B1F7),
    Color(0xFFF5D062),
    Color(0xFFC9B79A),
    Color(0xFFA9B8C9),
    Color(0xFFE59A9A),
  ];
  static const hair = [
    Color(0xFF5A3524),
    Color(0xFF2C2230),
    Color(0xFFC9793A),
    Color(0xFFE6C25A),
  ];
  static const skin = [
    Color(0xFFF0BF97),
    Color(0xFFC68A5E),
    Color(0xFF8C5A3C),
    Color(0xFFE3A981),
  ];
  static const boots = Color(0xFF3A2418);

  /// The app's own pages.
  static final pages = PageLook(
    look: (_) => const Look(
      name: 'Game pages',
      list: night,
      background: window,
      text: text,
      accent: gold,
      corners: Corners.square,
    ),
    lettering: () => const Lettering(title: _letters, label: _letters),
  );

  static const _letters = TextStyle(
    fontFamily: 'Pixelify Sans',
    fontFamilyFallback: [Palette.textFont],
    fontWeight: FontWeight.w500,
    height: 1.2,
  );
}
