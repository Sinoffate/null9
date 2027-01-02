import 'package:flutter/foundation.dart';
import 'package:global_keys/global_keys.dart';

import '../call/call_service.dart';
import '../hotkeys/hotkey_choices.dart';

/// Enlarges what this person shares or streams for everyone who watches.
class ShareZoom {
  /// [_callState] is what counts as this person's call here, as for the pause card.
  ShareZoom(this._calls, this._callState);

  final CallService _calls;
  final ValueListenable<CallState> _callState;

  Zooming get now {
    final stream = _calls.streaming.state.value;
    return stream.isOn ? stream.zooming : _callState.value.zooming;
  }

  void turn({required bool isOn}) {
    if (!now.isPossible || now.isOn == isOn) return;
    if (_calls.streaming.state.value.isOn) {
      _calls.streaming.zoom(isOn: isOn);
    } else {
      _calls.zoom(isOn: isOn);
    }
  }

  /// Follows the key for it, as long as the person holds that. Where the system isn't sure,
  /// viewers see everything again.
  /// Without [mayStart], it only ends.
  void onKey((HotkeyUse, HeldSign) change, {bool mayStart = true}) {
    final (use, sign) = change;
    if (use != HotkeyAction.zoom) return;
    turn(isOn: mayStart && sign == HeldSign.down);
  }
}
