import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_network.dart';
import 'package:null9/call/network_changes.dart';

void main() {
  const channel = MethodChannel('FlutterWebRTC.Method');
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('gives up a dead way sooner, for 10 seconds after each move', () {
    final said = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'null9PreferNetwork') said.add(call.arguments);
      return null;
    });
    fakeAsync((async) {
      CallNetwork.prefer(NetworkKind.mobile);
      async.elapse(const Duration(seconds: 9));
      expect(said, [
        {'kind': 'mobile', 'giveUpAfter': 500, 'checkEvery': 100},
      ]);
      CallNetwork.prefer(NetworkKind.wifi);
      async.elapse(const Duration(seconds: 9));
      expect(said.skip(1), [
        {'kind': 'wifi', 'giveUpAfter': 500, 'checkEvery': 100},
      ]);
      async.elapse(const Duration(seconds: 2));
      expect(said.skip(2), [
        {'kind': 'wifi', 'giveUpAfter': 0, 'checkEvery': 0},
      ]);
      async.elapse(const Duration(minutes: 1));
      expect(said, hasLength(3));
    });
  });

  test('does without it in a library that is not ours', () {
    fakeAsync((async) {
      CallNetwork.prefer(NetworkKind.other);
      async.elapse(const Duration(seconds: 11));
    });
  });
}
