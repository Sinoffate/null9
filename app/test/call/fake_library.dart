import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// The media library, with one receiver that says what a test wants.
class FakeLibrary {
  FakeLibrary(this._tester) {
    final messenger = _tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('FlutterWebRTC.Method'),
      (call) async {
        final about = call.arguments as Map?;
        if (call.method == 'keyProviderSetKey') {
          keys[(about!['participantId'], about['keyIndex'])] =
              about['key'] as Uint8List;
        }
        if (call.method == 'frameCryptorFactoryCreateFrameCryptor') {
          names.add(about!['participantId'] as String);
        }
        return switch (call.method) {
          'frameCryptorFactoryCreateKeyProvider' => {'keyProviderId': 'one'},
          'frameCryptorFactoryCreateFrameCryptor' => {
            'frameCryptorId': _listen('${++_made}'),
          },
          'frameCryptorSetKeyIndex' ||
          'frameCryptorSetEnabled' ||
          'keyProviderSetKey' => {'result': true},
          _ => null,
        };
      },
    );
  }

  final WidgetTester _tester;
  int _made = 0;
  final _events = <String, MockStreamHandlerEventSink>{};

  String _listen(String cryptor) {
    _tester.binding.defaultBinaryMessenger.setMockStreamHandler(
      EventChannel('FlutterWebRTC/frameCryptorEvent$cryptor'),
      MockStreamHandler.inline(
        onListen: (_, events) {
          _events[cryptor] = events;
        },
      ),
    );
    return cryptor;
  }

  final keys = <(Object?, Object?), Uint8List>{};

  /// Whose key each sender and receiver was given, in order.
  final names = <String>[];

  /// The decryption that was made first reports, or a later one.
  Future<void> report(String state, {int from = 1}) async {
    _events['$from']!.success({
      'event': 'frameCryptionStateChanged',
      'participantId': 'receiver',
      'state': state,
    });
    await _tester.pump();
    await _tester.pump();
  }
}
