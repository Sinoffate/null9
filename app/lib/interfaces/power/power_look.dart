import 'package:material_ui/material_ui.dart';

import '../../theme/lettering.dart';
import '../../theme/look.dart';
import '../../theme/palette.dart';
import '../page_look.dart';
import '../scene_fonts.dart';

/// The street by day or by night.
class StreetLook {
  const StreetLook._({
    required this.sky,
    required this.wires,
    required this.shadow,
    required this.line,
    required this.wall,
    required this.wallShade,
    required this.roof,
    required this.house,
    required this.houseShade,
    required this.glass,
    required this.road,
    required this.roadShade,
    required this.cloud,
    required this.cloudShade,
    required this.far,
    required this.tree,
    required this.mark,
    required this.pole,
    required this.poleShade,
  });

  /// From the top to the horizon.
  final List<Color> sky;
  final Color wires;

  /// The shadows of people.
  final Color shadow;
  final Color line,
      wall,
      wallShade,
      roof,
      house,
      houseShade,
      glass,
      road,
      roadShade,
      cloud,
      cloudShade,
      far,
      tree,
      mark,
      pole,
      poleShade;

  static const night = StreetLook._(
    sky: [Color(0xFF05060C), Color(0xFF1B2440), Color(0xFF3A2A44)],
    wires: Color(0xFF8FA9B8),
    shadow: Color(0xFF05060E),
    line: Color(0xFF060812),
    wall: Color(0xFF2B3152),
    wallShade: Color(0xFF1D2240),
    roof: Color(0xFF161A33),
    house: Color(0xFF262C4C),
    houseShade: Color(0xFF1B2040),
    glass: Color(0xFFFFD98A),
    road: Color(0xFF262A44),
    roadShade: Color(0xFF191C33),
    cloud: Color(0xFF222A4C),
    cloudShade: Color(0xFF1A2040),
    far: Color(0xFF141A36),
    tree: Color(0xFF16203A),
    mark: Color(0xFF5A6286),
    pole: Color(0xFF4A5270),
    poleShade: Color(0xFF2C3250),
  );
  static const day = StreetLook._(
    sky: [Color(0xFFCFDCEE), Color(0xFFEEF0F6), Color(0xFFFDF6F0)],
    wires: Color(0xFF17131A),
    shadow: Color(0xFF4A3A58),
    line: Color(0xFF5B4A66),
    wall: Color(0xFFE9DFE4),
    wallShade: Color(0xFFBFB0C6),
    roof: Color(0xFF8C84A4),
    house: Color(0xFFFBF5F3),
    houseShade: Color(0xFFD3C6D8),
    glass: Color(0xFFA9BFD6),
    road: Color(0xFFE2D9E0),
    roadShade: Color(0xFFB6A7C2),
    cloud: Color(0xFFFFFFFF),
    cloudShade: Color(0xFFDCD6EA),
    far: Color(0xFFC9C2DA),
    tree: Color(0xFF8FA59A),
    mark: Color(0xFFFFFFFF),
    pole: Color(0xFF8F8595),
    poleShade: Color(0xFF5F5570),
  );
}

/// Every other colour, and the fonts, of the power lines. They are its own and not those of
/// the theme, because the room full of old screens is the point of it.
abstract final class PowerLook {
  static const room = Color(0xFF0C0A10), frame = Color(0xFF1D1820);
  static const plate = Color(0xFF17131A), paper = Color(0xFFFFFFFF);

  /// The line of this person's call.
  static const mine = Color(0xFFE02A30), mineTag = Color(0xFFB81D24);
  static const plastic = Color(0xFFB9B2A2), plasticEdge = Color(0xFF6D675B);
  static const glass = Color(0xFF06100E),
      glassOpen = Color(0xFF1D5648),
      glow = Color(0xFF9CC9BD);
  static const key = Color(0xFFCFC8B6),
      keyEdge = Color(0xFFA39C8A),
      keyOn = Color(0xFFFFC24A),
      keyOnEdge = Color(0xFFB9811A),
      keyLeave = Color(0xFFFF927C),
      keyLeaveEdge = Color(0xFFB9523F);
  static const machine = Color(0xFFC9473F), speck = Color(0xFFA3122A);
  static const tubeEmpty = Color(0xFF123A35), tubeFull = Color(0xFF37A894);
  static const whisper = Color(0xFFCFC4CF);

  static TextStyle get label => TextStyle(
    fontFamily: SceneFont.dotGothic16.family,
    fontFamilyFallback: const [Palette.textFont],
    height: 1.2,
    color: paper,
  );
  static TextStyle get eerie => TextStyle(
    fontFamily: SceneFont.zenOldMincho.family,
    fontFamilyFallback: const [Palette.textFont],
    height: 1.35,
    color: whisper,
  );

  /// The desk, with the panel about the call, and the screen with the messages.
  static final desk = Palette.of(
    const Look(
      name: 'Power lines',
      list: Color(0xFF0B1B17),
      background: Color(0xFF0A1D19),
      text: Color(0xFFDCEBE4),
      accent: keyOn,
      corners: Corners.square,
    ),
  );

  static TextStyle get _boldLabel =>
      label.copyWith(fontWeight: FontWeight.bold);

  /// The app's own pages.
  static final pages = PageLook(
    look: (_) => const Look(
      name: 'Power lines pages',
      list: Color(0xFF0B1B17),
      background: Color(0xFF0A1D19),
      text: Color(0xFFDCEBE4),
      accent: keyOn,
      corners: Corners.square,
      scene: Scene.city,
      sceneColour: glow,
    ),
    // Its thin strokes are hard to read here, also over lit windows.
    lettering: () => Lettering(title: _boldLabel, label: _boldLabel),
    sceneStrength: 0.5,
  );
}
