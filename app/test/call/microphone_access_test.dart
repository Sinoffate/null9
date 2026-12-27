import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/microphone_access.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Android', () {
    const access = AndroidMicrophoneAccess();
    final asked = <String>[];

    void answer(Object? answer) => TestDefaultBinaryMessengerBinding
        .instance
        .defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('null9/microphone'), (
          call,
        ) async {
          asked.add(call.method);
          return answer;
        });
    setUp(asked.clear);

    for (final (word, problem) in [
      ('refused', MicrophoneProblem.refused),
      ('blocked', MicrophoneProblem.blocked),
      ('missing', MicrophoneProblem.missing),
      (null, null),
    ]) {
      test('says $word', () async {
        answer(word);
        expect(await access.ask(), problem);
        expect(await access.look(), problem);
        // Looking must never show the person a question.
        expect(asked, ['ask', 'look']);
      });
    }

    test('opens the settings, or says that it could not', () async {
      answer(true);
      expect(await access.openSettings(), isTrue);
      answer(false);
      expect(await access.openSettings(), isFalse);
    });
  });

  test('Linux only misses a microphone', () async {
    var list = const [AudioDevice(id: 'm1', name: 'Desk microphone')];
    final access = ListedMicrophoneAccess(() async => list);
    expect(await access.ask(), isNull);
    list = const [];
    expect(await access.ask(), MicrophoneProblem.missing);
    expect(await access.look(), MicrophoneProblem.missing);
    expect(await access.openSettings(), isFalse);
  });
}
