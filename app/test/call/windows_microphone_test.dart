@TestOn('windows')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/microphone_access.dart';
import 'package:null9/call/windows_microphone.dart';

/// Build machines have no microphone, so there this only shows that Windows takes the
/// calls.
void main() {
  test('finds a microphone, or says that there is none', () async {
    const access = WindowsMicrophoneAccess();
    for (var i = 0; i < 3; i++) {
      expect(await access.look(), anyOf(isNull, MicrophoneProblem.missing));
    }
  });

  test('names the microphone for calls, unless there is none', () {
    for (var i = 0; i < 3; i++) {
      // Endpoint IDs of microphones begin like this.
      expect(findWindowsDefault(), anyOf(isNull, startsWith('{0.0.1.')));
    }
  });
}
