import 'package:material_ui/material_ui.dart';

import '../../theme/lettering.dart';
import '../../theme/look.dart';
import '../../theme/palette.dart';
import '../page_look.dart';
import '../scene_fonts.dart';

/// Every colour and font of the arcade hall. They are its own and not those of the theme,
/// because a dark room full of lit machines is the point of it.
abstract final class ArcadeLook {
  static const wall = Color(0xFF17222B), wallLow = Color(0xFF22323C);
  static const carpet = Color(0xFF241A2E), seam = Color(0xFF0D1216);
  static const ink = Color(0xFFFFFFFF), night = Color(0xFF0B1014);

  /// Lit signs, and what can be pressed.
  static const lamp = Color(0xFFFFD23F);
  static const plate = Color(0xE60B1014);

  /// The glass of a machine, and the light of what is on it.
  static const glass = Color(0xFF0A161A), glow = Color(0xFF7CF0C8);
  static const metal = Color(0xFF39464F), dust = Color(0xFF8FA0AA);

  /// The scraps of colour in the carpet.
  static const scraps = [
    Color(0xFF7A3B57),
    Color(0xFF2E6A6B),
    Color(0xFF7C6430),
    Color(0xFF4A4382),
  ];

  /// One of these is the colour of each machine. White letters stand on them.
  static const cabinets = [
    Color(0xFFB3322F),
    Color(0xFF1F6F78),
    Color(0xFF3D5AA8),
    Color(0xFF8A4A12),
    Color(0xFF2F7040),
    Color(0xFF8C3A78),
  ];

  /// One of these is the colour of each person.
  static const people = [
    Color(0xFFFF9B7D),
    Color(0xFF8FD6FF),
    Color(0xFFCBE07A),
    Color(0xFFF7B1DC),
    Color(0xFFF5D062),
    Color(0xFF86E0D2),
    Color(0xFFC3B4FF),
    Color(0xFFFFB45C),
    Color(0xFFA5E8A0),
    Color(0xFFF08F9B),
  ];

  /// The one weight that this font has here.
  static const _weight = FontWeight.w600;
  static TextStyle get label => TextStyle(
    fontFamily: SceneFont.oswald.family,
    fontFamilyFallback: const [Palette.textFont],
    fontWeight: _weight,
    height: 1.2,
    letterSpacing: 0.3,
    color: ink,
  );
  static TextStyle get title => TextStyle(
    fontFamily: SceneFont.oswald.family,
    fontFamilyFallback: const [Palette.textFont],
    fontWeight: _weight,
    height: 1.15,
    letterSpacing: 0.6,
    color: ink,
  );

  static const _hall = Look(
    name: 'Arcade hall',
    list: Color(0xFF22323C),
    background: Color(0xFF131C23),
    text: ink,
    accent: lamp,
  );

  /// The hall, the panel about the call, and the board with the messages.
  static final hall = Palette.of(_hall);

  /// The app's own pages.
  static final pages = PageLook(
    look: (_) => _hall.copyWith(
      name: 'Arcade pages',
      scene: Scene.grid,
      sceneColour: const Color(0xFF2E6A6B),
    ),
    lettering: () => Lettering(title: title, label: label),
  );
}
