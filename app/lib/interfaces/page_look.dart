import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../seasons/season.dart';
import '../state/settings.dart';
import '../theme/half_of_day.dart';
import '../theme/lettering.dart';
import '../theme/look.dart';
import '../theme/palette.dart';
import 'app_interface.dart';
import 'scene_fonts.dart';

/// How the pages of the normal view look while an interface is chosen: search, streams,
/// settings, menus and windows. An interface that is a picture has colours of its own, and
/// without this its pages would have those of the theme.
class PageLook {
  PageLook({
    required this.look,
    required this.lettering,
    this.listAccent,
    this.sceneStrength = 1,
  });

  /// Its colours, corners and backdrop. Everything else stays as the person has it.
  final Look Function(Settings settings) look;

  /// Asked again for each palette, because the font can change.
  final Lettering Function() lettering;

  /// Marks talking on the list of channels. Null for the accent of [look].
  final Color? listAccent;

  /// Less than 1 makes the backdrop fainter.
  final double sceneStrength;

  final _kept = _Kept();

  Palette of(Settings settings) {
    final Settings(shownLook: Look(:side, :spacing, :textSize)) = settings;
    return _kept.of(
      settings,
      look(settings).copyWith(side: side, spacing: spacing, textSize: textSize),
      lettering: lettering(),
      listAccent: listAccent,
      sceneStrength: sceneStrength,
    );
  }
}

/// The last palette, so that a new one is only made for new colours. With each new one, the
/// whole app is drawn again. The sizes of its buttons depend on the platform, which changes
/// between tests.
class _Kept {
  ((Look, bool, bool, bool, TargetPlatform, String?), Palette)? _last;

  Palette of(
    Settings settings,
    Look look, {
    Lettering? lettering,
    Color? listAccent,
    double sceneStrength = 1,
  }) {
    final Settings(:showsRoleColours, :showsChannelLooks, :hasAnySeason) =
        settings;
    final from = (
      look,
      showsRoleColours,
      showsChannelLooks,
      hasAnySeason,
      defaultTargetPlatform,
      SceneFont.standIn,
    );
    if (_last case (final before, final palette)? when before == from) {
      return palette;
    }
    final palette = Palette.of(
      look,
      showsRoleColours: showsRoleColours,
      showsChannelLooks: showsChannelLooks,
      lettering: lettering,
      listAccent: listAccent,
      sceneStrength: sceneStrength,
      hasSeasons: hasAnySeason,
    );
    _last = (from, palette);
    return palette;
  }
}

final _own = _Kept();

/// The colours of the person's own theme of now, whatever the interface.
Palette ownPalette(Settings settings) => _own.of(settings, settings.shownLook);

final _halves = {for (final half in HalfOfDay.values) half: _Kept()};

/// The colours of the theme for one half of the day, whether or not it is on screen.
Palette halfPalette(Settings settings, HalfOfDay half) =>
    _halves[half]!.of(settings, settings.lookFor(half));

/// The colours of the whole app, apart from what an interface draws itself.
Palette appPalette(Settings settings) =>
    chosenInterface(settings)?.pages?.call(settings) ?? ownPalette(settings);
