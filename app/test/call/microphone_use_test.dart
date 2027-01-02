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

  group('listening for trouble', () {
    test('counts how often the microphone closed', () {
      final track = Object();
      use.opened(track);
      expect(use.closings, 0);
      use.closing(track);
      use.opened(track);
      use.closing(track);
      expect(use.closings, 2);
    });

    late List<bool> listened;
    setUp(() => use = MicrophoneUse((_) {}, (listened = []).add));

    test('needs a wish and an open microphone', () {
      use.wantsTrouble = true;
      expect(listened, isEmpty);
      use.opened('call');
      expect(listened, [true]);
      use.closing('call');
      expect(listened, [true, false]);
      use
        ..wantsTrouble = false
        ..opened('call');
      expect(listened, [true, false]);
      use.wantsTrouble = true;
      expect(listened.last, isTrue);
      use.wantsTrouble = false;
      expect(listened.last, isFalse);
    });

    test('goes on for a check when nobody wants to be told in calls', () {
      use
        ..wantsTrouble = true
        ..isChecking = true;
      expect(listened, isEmpty);
      use.opened('check');
      expect(listened, [true]);
      // A call that ends meanwhile doesn't end it.
      use.wantsTrouble = false;
      expect(listened, [true]);
      use.closing('check');
      expect(listened, [true, false]);
      use
        ..isChecking = false
        ..opened('call');
      expect(listened, [true, false]);
    });

    test('is not started by what only shows the level', () {
      use
        ..wantsTrouble = true
        ..add('level');
      expect(listened, isEmpty);
    });

    test('goes on until the last one closes', () {
      use
        ..wantsTrouble = true
        ..opened('call')
        ..opened('viewers')
        ..closing('call');
      expect(listened, [true]);
      use.closing('viewers');
      expect(listened, [true, false]);
    });
  });

  test('lifts a soft voice only while a track is open', () {
    final open = <bool>[];
    MicrophoneUse((_) {}, (_) {}, open.add)
      ..opened('call')
      ..opened('viewers')
      ..closing('call')
      ..closing('viewers');
    expect(open, [true, true, true, false]);
  });
}
