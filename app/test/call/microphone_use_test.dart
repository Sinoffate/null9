import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/microphone_use.dart';

void main() {
  late List<bool> told;
  late MicrophoneUse use;
  setUp(() => use = MicrophoneUse((told = []).add));

  test('wakes at once', () {
    use.add('call');
    expect(told, [false]);
  });

  test('rests a moment after the last one closed', () {
    fakeAsync((time) {
      use
        ..add('call')
        ..add('whisper')
        ..remove('call');
      time.elapse(MicrophoneUse.delay * 2);
      expect(told, isNot(contains(true)));
      use.remove('whisper');
      time.elapse(MicrophoneUse.delay ~/ 2);
      expect(told, isNot(contains(true)));
      time.elapse(MicrophoneUse.delay);
      expect(told.last, isTrue);
    });
  });

  test('does not rest when something opens again meanwhile', () {
    fakeAsync((time) {
      use
        ..add('call')
        ..remove('call');
      time.elapse(MicrophoneUse.delay ~/ 2);
      use.add('call');
      time.elapse(MicrophoneUse.delay * 2);
      expect(told.last, isFalse);
    });
  });

  test('closing again does not put off the rest', () {
    fakeAsync((time) {
      use
        ..add('call')
        ..remove('call');
      time.elapse(MicrophoneUse.delay * 0.6);
      use.remove('call');
      time.elapse(MicrophoneUse.delay * 0.6);
      expect(told.last, isTrue);
    });
  });

  // The noise remover always starts awake.
  test('says again how it is', () {
    fakeAsync((time) {
      use.tell();
      expect(told, [true]);
      use
        ..add('call')
        ..tell();
      expect(told, [true, false, false]);
      use
        ..remove('call')
        ..tell();
      expect(told.last, isFalse);
      time.elapse(MicrophoneUse.delay * 2);
      use.tell();
      expect(told.sublist(4), [true, true]);
    });
  });
}
