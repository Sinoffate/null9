import 'package:material_ui/material_ui.dart';

import '../../theme/lettering.dart';
import '../../theme/look.dart';
import '../../theme/palette.dart';
import '../page_look.dart';
import '../scene_fonts.dart';

/// Every colour and font of the old radio.
///
/// They are its own and not those of the theme, because the radio is a picture of a thing.
abstract final class RadioLook {
  static const wall = Color(0xFF1B2A2B), stripe = Color(0xFF213435);
  static const shelf = Color(0xFF0E1516);
  static const body = Color(0xFFA81F27),
      side = Color(0xFF6F1218),
      shine = Color(0xFFD9575A);
  static const hollow = Color(0xFF3D0A0E);
  static const cloth = Color(0xFFC79A55), slat = Color(0xFF6A4520);
  static const cream = Color(0xFFFBECCB), brass = Color(0xFFFFD58A);
  static const glassOn = Color(0xFFFFCF7A), glassOff = Color(0xFFC99A5A);
  static const print = Color(0xFF4A1C08), needle = Color(0xFFD3182B);
  static const socket = Color(0xFF15110F);
  static const key = Color(0xFFF2E4C2),
      keyDown = Color(0xFFFFB23E),
      keyInk = Color(0xFF2A0D08);
  static const keyRead = Color(0xFFCDBB94);
  static const join = Color(0xFFFF7A4D),
      onAir = Color(0xFFFFDF9A),
      noJoin = Color(0xFF7A3A34),
      noJoinInk = Color(0xFFF2CFC4);
  static const eyeBack = Color(0xFF143A22), eye = Color(0xFF7DFF9A);

  /// Any letter that these fonts lack comes from the app's own.
  static const _others = [Palette.textFont];

  /// The panel about the call, on the front of the radio.
  static final plate = Palette.of(
    const Look(
      name: 'Radio plate',
      list: hollow,
      background: hollow,
      text: cream,
      accent: brass,
    ),
  );

  /// The sheet with the messages.
  static final paper = Palette.of(
    const Look(
      name: 'Radio paper',
      list: hollow,
      background: Color(0xFFF4ECD6),
      text: Color(0xFF1C1713),
      accent: Color(0xFFA81F27),
      corners: Corners.square,
    ),
  );

  static TextStyle get title => TextStyle(
    fontFamily: SceneFont.limelight.family,
    fontFamilyFallback: _others,
    fontWeight: FontWeight.normal,
    height: 1.1,
  );
  static TextStyle get label => TextStyle(
    fontFamily: SceneFont.josefinSans.family,
    fontFamilyFallback: _others,
    fontVariations: const [FontVariation.weight(600)],
    height: 1.25,
  );

  /// The app's own pages.
  static final pages = PageLook(
    look: (_) => const Look(
      name: 'Radio pages',
      list: hollow,
      background: Color(0xFFF4ECD6),
      text: Color(0xFF1C1713),
      accent: Color(0xFFD9A441),
      corners: Corners.square,
    ),
    lettering: () => Lettering(title: title, label: label),
  );
}
