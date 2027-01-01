import 'package:flutter/widgets.dart';

import '../../state/settings.dart';
import '../../theme/lettering.dart';
import '../../theme/look.dart';
import '../../theme/palette.dart';
import '../page_look.dart';
import '../scene_fonts.dart';

/// The colours of the Grim Engine. They don't come from the person's theme, because the rust is
/// the point. Only what is drawn uses them directly. Everything that the app lends out gets one
/// of the three looks below, so that its text and warnings stay readable.
abstract final class GrimColours {
  static const black = Color(0xFF050404);
  static const soot = Color(0xFF0A0708);
  static const iron = Color(0xFF15100E);
  static const wood = Color(0xFF170F0A);
  static const oxblood = Color(0xFF260909);
  static const rust = Color(0xFF6D5229);
  static const brass = Color(0xFF8F6D33);
  static const gold = Color(0xFFF0C766);
  static const bone = Color(0xFFE9DCBC);
  static const dust = Color(0xFFCDBF9E);
  static const ember = Color(0xFFFF5A26);
  static const blood = Color(0xFF8D1713);
  static const parchment = Color(0xFFAB9A72);
  static const parchmentDark = Color(0xFFA3916A);
  static const ink = Color(0xFF1C1210);

  static const red = Color(0xFFD8452C);
  static const amber = Color(0xFFCF9A35);
  static const violet = Color(0xFFB48AD6);
  static const green = Color(0xFF6FA07C);
  static const blue = Color(0xFF6F8FB0);
  static const unlit = Color(0xFF241D1B);

  /// Every ink that the engine writes with, and what it writes on.
  static const texts = [
    (bone, soot),
    (bone, iron),
    (bone, oxblood),
    (bone, blood),
    (dust, iron),
    (dust, unlit),
    (gold, iron),
    (gold, oxblood),
    (gold, wood),
    (ink, parchment),
    (ink, parchmentDark),
    (ink, bone),
    (ink, amber),
    (black, red),
    (black, amber),
    (black, violet),
    (black, green),
    (black, blue),
  ];

  /// For the people and the rest of the machine.
  static const stoneLook = Look(
    name: 'Stone',
    list: iron,
    background: iron,
    text: bone,
    accent: gold,
    corners: Corners.square,
  );

  /// For the open channel. The dirt makes the paper darker than [parchment] in places, so the
  /// text is made for something darker.
  static const paperLook = Look(
    name: 'Paper',
    list: wood,
    background: Color(0xFF9F8E68),
    text: Color(0xFF140C0A),
    accent: Color(0xFF7C100E),
    corners: Corners.square,
  );

  /// For the buttons that just work.
  static const plainLook = Look(
    name: 'Plain',
    list: Color(0xFFC8C8C8),
    background: Color(0xFFFFFFFF),
    text: Color(0xFF1A1A1A),
    accent: Color(0xFF553A00),
    corners: Corners.square,
  );

  /// The app's own pages.
  static final pages = PageLook(
    look: (_) => const Look(
      name: 'Engine pages',
      list: soot,
      background: iron,
      text: bone,
      accent: gold,
      corners: Corners.square,
      scene: Scene.embers,
      sceneColour: blood,
    ),
    lettering: () => Lettering(
      title: GrimFonts.titleStyle(24),
      label: GrimFonts.textStyle(16),
    ),
  );
}

/// The palettes that the app's own parts get here, each made once. Warnings on the plain
/// panel are a strong red on a light grey, because the usual one turns brown there.
Palette grimPalette(Look look, Settings settings) {
  final Settings(:showsRoleColours, :showsChannelLooks) = settings;
  final isPlain = look == GrimColours.plainLook;
  return _palettes[(
    look.name,
    showsRoleColours,
    showsChannelLooks,
  )] ??= Palette.of(
    look,
    showsRoleColours: showsRoleColours,
    showsChannelLooks: showsChannelLooks,
    bar: isPlain ? const Color(0xFFDEDEDE) : null,
    listDanger: isPlain ? const Color(0xFF960000) : Palette.leaveColour,
  );
}

final _palettes = <(String, bool, bool), Palette>{};

/// The two typefaces of the engine. The app's own typeface stands in for letters that they
/// lack.
abstract final class GrimFonts {
  static const all = [SceneFont.grenze, SceneFont.grenzeGotisch];

  static TextStyle titleStyle(
    double size, {
    Color color = GrimColours.gold,
    double weight = 700,
    double height = 1,
  }) => TextStyle(
    fontFamily: SceneFont.grenzeGotisch.family,
    fontFamilyFallback: const [Palette.textFont],
    fontSize: size,
    height: height,
    color: color,
    fontVariations: [FontVariation.weight(weight)],
  );

  static TextStyle textStyle(
    double size, {
    Color color = GrimColours.bone,
    double weight = 600,
    double height = 1.15,
  }) => TextStyle(
    fontFamily: SceneFont.grenze.family,
    fontFamilyFallback: const [Palette.textFont],
    fontSize: size,
    height: height,
    color: color,
    fontVariations: [FontVariation.weight(weight)],
  );
}
