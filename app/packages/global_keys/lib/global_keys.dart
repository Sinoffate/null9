/// Tells the app whether the talk key is held and when a hotkey is pressed, also while
/// another app is in front. Also tells how long nobody has used the computer,
/// and whether the desktop says if it is light or dark.
///
/// Nothing here reads, keeps or logs any other key.
library;

export 'src/held_keys.dart' show HeldKeysWatcher, HeldSign;
export 'src/hold_trigger.dart';
export 'src/hold_watcher.dart' show HoldWatcher;
export 'src/hotkey.dart';
export 'src/hotkey_watcher.dart';
export 'src/portal_shortcuts.dart';
export 'src/start_result.dart';
export 'src/system.dart';
