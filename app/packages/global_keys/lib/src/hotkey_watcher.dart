import 'hotkey.dart';
import 'start_result.dart';

/// Watches the hotkeys, and tells when one is pressed.
abstract interface class HotkeyWatcher {
  /// The name of the action whose hotkey went down. Once for each press, also when the key
  /// stays down.
  Stream<String> get presses;

  /// Fires when watching ends by itself. The hotkeys do nothing until [start] is called
  /// again.
  Stream<void> get lost;

  /// Starts watching [hotkeys], by the names of their actions, instead of any earlier ones.
  /// Answers for each of them. On Wayland this can show a prompt and then waits for the
  /// person.
  Future<Map<String, StartResult>> start(Map<String, Hotkey> hotkeys);

  Future<void> stop();
}
