import 'dart:io';

import '../state/settings.dart';
import 'big_screen.dart';

/// Whether this device opens Null9 in big screen mode.
/// Without a choice, only a TV does.
extension BigScreenStart on Settings {
  static const _starts = 'big_screen.starts';

  bool get startsInBigScreen => choice<bool>(_starts) ?? isTv;
  set startsInBigScreen(bool starts) => setChoice(_starts, starts);

  /// Whether the person never said if they want it.
  bool get neverChoseBigScreen => choice<bool>(_starts) == null;
}

/// Whether Steam runs in its gaming mode, where a gamepad may be all there is.
bool isSteamGamingMode([Map<String, String>? environment]) {
  final all = environment ?? Platform.environment;
  return all['SteamGamepadUI'] == '1' ||
      (all['XDG_CURRENT_DESKTOP'] ?? '').toLowerCase().contains('gamescope');
}

/// Opens the app in the mode that the person wants on this device. Answers whether to ask
/// them about it.
///
/// The mode is chosen for one time only, unless they said otherwise. In Steam's gaming mode
/// it opens once by itself, because a question in the normal view could not be answered with
/// a gamepad.
bool startBigScreen(Settings settings, {required bool isGamingMode}) {
  if (!settings.triesLater) return false;
  final asks = isGamingMode && settings.neverChoseBigScreen;
  if (settings.startsInBigScreen || asks) {
    settings.interface = BigScreen.id;
  } else if (settings.interface == BigScreen.id) {
    settings.interface = null;
  }
  return asks;
}
