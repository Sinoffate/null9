@TestOn('windows')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/microphone_access.dart';

/// Build machines have no microphone, so there this only shows that Windows takes the
/// calls.
void main() {
  test('finds a microphone, or says that there is none', () async {
    const access = WindowsMicrophoneAccess();
    for (var i = 0; i < 3; i++) {
      expect(await access.look(), anyOf(isNull, MicrophoneProblem.missing));
    }
  });
}
