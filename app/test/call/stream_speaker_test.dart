import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/stream_speaker.dart';

void main() {
  const desk = AudioDevice(id: 'desk', name: 'Desk speakers');
  late List<String> done;
  late Set<String> gone;
  late bool isRefused;
  late StreamSpeaker<String> speaker;

  setUp(() {
    done = [];
    gone = {};
    isRefused = false;
    speaker = StreamSpeaker(
      tell: (method, arguments) async {
        if (gone.contains(arguments['trackId'])) throw StateError('gone');
        if (isRefused && method == 'null9UseSecondDevice') {
          throw StateError('refused');
        }
        done.add([method, ...arguments.values].join(' '));
        return method == 'null9SecondDevice'
            ? {'status': 2, 'lateMs': 61.5}
            : null;
      },
      setVolume: (volume, track) async => done.add('$track at $volume'),
      idOf: (track) => track,
    );
  });

  List<String> since() {
    final all = done;
    done = [];
    return all;
  }

  test('plays as before while no speaker is chosen', () async {
    await speaker.play('a', 0.5);
    expect(since(), ['a at 0.5']);
  });

  test('moves what plays already, and what comes later', () async {
    await speaker.play('a', 0.5);
    since();
    await speaker.use(desk);
    expect(since(), [
      'null9UseSecondDevice desk',
      'null9MoveTrack a 0.5',
      // Or both speakers would play it.
      'a at 0.0',
    ]);
    await speaker.play('b', 1);
    expect(since(), ['null9MoveTrack b 1.0', 'b at 0.0']);
    await speaker.play('b', 0.2);
    expect(since(), ['null9MoveTrack b 0.2', 'b at 0.0']);
  });

  test('brings everything back at the volume that it has now', () async {
    await speaker.use(desk);
    await speaker.play('a', 0.5);
    await speaker.play('a', 0.7);
    since();
    await speaker.use(null);
    expect(since(), [
      'a at 0.7',
      'null9MoveTrackBack a',
      'null9UseSecondDevice ',
    ]);
  });

  test('everything stays where it is if the speaker is refused', () async {
    await speaker.play('a', 0.5);
    isRefused = true;
    await expectLater(speaker.use(desk), throwsStateError);
    since();
    await speaker.play('a', 0.7);
    expect(since(), contains('a at 0.7'));
  });

  test('a track that is gone keeps nothing else from moving', () async {
    await speaker.play('a', 1);
    await speaker.play('b', 1);
    gone.add('a');
    since();
    await speaker.use(desk);
    expect(since(), contains('null9MoveTrack b 1.0'));
    await expectLater(speaker.play('a', 1), throwsStateError);
  });

  test('says how late the speaker is', () async {
    final (:status, :late) = await speaker.look();
    expect(status, StreamSpeakerStatus.playing);
    expect(late.inMilliseconds, 61);
  });
}
