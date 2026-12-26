import 'dart:async';

import 'package:global_keys/global_keys.dart';

class FakeHotkeyWatcher implements HotkeyWatcher {
  final _presses = StreamController<String>.broadcast(sync: true);
  final _lost = StreamController<void>.broadcast(sync: true);
  Map<String, Hotkey>? watching;
  final starts = <Map<String, Hotkey>>[];

  /// What the next starts answer, by the id of the hotkey.
  final results = <String, StartResult>{};

  void press(String action) => _presses.add(action);

  void lose() {
    watching = null;
    _lost.add(null);
  }

  @override
  Stream<String> get presses => _presses.stream;

  @override
  Stream<void> get lost => _lost.stream;

  @override
  Future<Map<String, StartResult>> start(Map<String, Hotkey> hotkeys) async {
    starts.add(hotkeys);
    watching = hotkeys;
    return hotkeys.map(
      (action, hotkey) =>
          MapEntry(action, results[hotkey.id] ?? const Watching()),
    );
  }

  @override
  Future<void> stop() async => watching = null;
}
