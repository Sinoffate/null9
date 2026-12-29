import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/media_keys.dart';
import 'package:null9/call/recorded_tracks.dart';
import 'package:null9/call/recording_agreement.dart';
import 'package:null9/call/whisper_agreement.dart';

void main() {
  late List<Map<String, Object?>> sent;
  late List<RecordingEnd> ended;
  late bool isConnected;
  late RecordingAgreement agreement;

  setUp(() {
    sent = [];
    ended = [];
    isConnected = true;
    agreement = RecordingAgreement(
      channelId: 'room',
      send: sent.add,
      onChanged: () {},
      onEnded: ended.add,
      isConnected: () => isConnected,
    );
  });

  List<Object?> types() => [for (final one in sent) one['type']];

  void say(String type, Map<String, Object?> rest, {String channel = 'room'}) =>
      agreement.receive({'type': type, 'channel_id': channel, ...rest});

  void signs(List<String> ids, {String channel = 'room'}) =>
      say('call_recordings', {
        'recordings': [
          for (final id in ids)
            {'recording_id': id, 'user_id': 'mako', 'session_id': '1'},
        ],
      }, channel: channel);

  /// Starts one, and lets the server pass it on.
  String start(FakeAsync time) {
    agreement.start();
    final id = sent.last['recording_id']! as String;
    signs([id]);
    say('call_record_seen', {'recording_id': id, 'seen': <String>[]});
    time.flushMicrotasks();
    expect(agreement.mine, id);
    return id;
  }

  test('starts once the server has passed on the sign', () {
    fakeAsync((time) {
      var isDone = false;
      agreement.start().then((why) {
        expect(why, isNull);
        isDone = true;
      });
      final id = sent.single['recording_id']! as String;
      signs([id]);
      time.elapse(const Duration(seconds: 1));
      expect((isDone, agreement.mine), (false, null));
      // Someone else's list is not ours.
      say('call_record_seen', {
        'recording_id': 'other',
        'seen': ['ben:1'],
      });
      expect((agreement.mine, agreement.seen.length), (null, 0));
      say('call_record_seen', {
        'recording_id': id,
        'seen': ['ben:1'],
      });
      time.flushMicrotasks();
      expect((isDone, agreement.mine), (true, id));
      expect(agreement.seen, {'ben:1'});
      agreement.stop();
      expect(types().last, 'call_record_stop');
      expect((agreement.mine, agreement.seen.length), (null, 0));
      expect(ended, isEmpty);
      sent.clear();
      time.elapse(const Duration(minutes: 1));
      expect(sent, isEmpty);
    });
  });

  test('says why it does not start', () {
    fakeAsync((time) {
      final answers = <RecordingEnd?>[];
      agreement.start().then(answers.add);
      say('call_refused', {'about': 'call_record', 'code': 'forbidden'});
      time.flushMicrotasks();
      agreement.start().then(answers.add);
      time.elapse(const Duration(seconds: 9));
      isConnected = false;
      agreement.start().then(answers.add);
      time.flushMicrotasks();
      expect(answers, [
        RecordingEnd.notAllowed,
        RecordingEnd.noServer,
        RecordingEnd.noServer,
      ]);
      // There was nothing to end.
      expect(ended, isEmpty);
    });
  });

  test('ends at once, and for good, when the sign can\'t be kept', () {
    for (final (what, why) in <(void Function(FakeAsync), RecordingEnd)>[
      ((_) => agreement.disconnected(), RecordingEnd.noServer),
      ((_) => signs([]), RecordingEnd.endedByServer),
      (
        (_) =>
            say('call_refused', {'about': 'call_record', 'code': 'forbidden'}),
        RecordingEnd.notAllowed,
      ),
      // The server is there, but says nothing.
      (
        (time) => time.elapse(const Duration(seconds: 9)),
        RecordingEnd.noServer,
      ),
    ]) {
      ended.clear();
      fakeAsync((time) {
        final id = start(time);
        what(time);
        expect(ended, [why]);
        expect((agreement.mine, agreement.seen.length), (null, 0));
        // The server is told as well, and what it still says changes nothing.
        expect(types().last, 'call_record_stop');
        signs([id]);
        say('call_record_seen', {
          'recording_id': id,
          'seen': ['ben:1'],
        });
        expect((agreement.mine, agreement.seen.length), (null, 0));
        time.elapse(const Duration(minutes: 1));
        expect(ended, [why]);
      });
    }
  });

  test('goes on for as long as the server answers', () {
    fakeAsync((time) {
      final id = start(time);
      for (var i = 0; i < 20; i++) {
        time.elapse(const Duration(seconds: 3));
        say('call_record_seen', {'recording_id': id, 'seen': <String>[]});
      }
      expect(types().where((type) => type == 'call_record'), hasLength(21));
      // Asking too often is no reason to stop.
      say('call_refused', {'about': 'call_record', 'code': 'slow_down'});
      expect((agreement.mine, ended.length), (id, 0));
      agreement.close();
      time.elapse(const Duration(minutes: 1));
    });
  });

  test('confirms a sign only once it is shown, and again if asked', () {
    signs(['a']);
    signs(['b'], channel: 'elsewhere');
    expect(agreement.signs.single.personId, 'mako:1');
    expect(sent, isEmpty);
    agreement
      ..confirm('a')
      ..confirm('a')
      ..confirm('b');
    expect(sent, [
      {'type': 'call_record_seen', 'channel_id': 'room', 'recording_id': 'a'},
    ]);
    // After joining anew, or when another one starts.
    signs(['a', 'c']);
    expect(sent, hasLength(2));
    expect(sent.last['recording_id'], 'a');
    // One that was gone in between is a new one.
    signs(['c']);
    signs(['a', 'c']);
    expect(sent, hasLength(2));
  });

  test('holds only people, by the keys that their sound uses', () {
    final whisper = Whisper.nameOf('g1');
    expect(mayRecord('ben:1', seen: {'ben:1'}), isTrue);
    expect(mayRecord('ben:1', seen: {'cleo:1'}), isFalse);
    expect(mayRecord(null, seen: {'ben:1'}), isFalse);
    // Even if a changed server says that whispers have seen the sign.
    expect(mayRecord(whisper, seen: {'ben:1', whisper}), isFalse);
    for (final share in ['watch:s1', 'watch-sound:s1', 'watch-voice:s1']) {
      expect(mayRecord(share, seen: {'ben:1', share}), isFalse);
    }
  });

  test('holds the soundboard of someone who has seen the sign', () {
    final sounds = soundKeyOf('ben:1');
    expect(mayRecord(sounds, seen: {'ben:1'}), isTrue);
    expect(mayRecord(sounds, seen: {'cleo:1', sounds}), isFalse);
  });
}
