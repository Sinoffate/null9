import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/placed_tracks.dart';

void main() {
  late List<(String, Map<String, Object>)> told;
  late int speaker;
  late int voice;
  late bool isGone;
  late PlacedTracks tracks;

  setUp(() {
    told = [];
    (speaker, voice, isGone) = (2, 2, false);
    tracks = PlacedTracks(
      tell: (method, arguments) async {
        told.add((method, arguments));
        if (isGone) throw StateError('No such track');
        return voice;
      },
      channels: () async => speaker,
    );
  });

  test('only tells the library what changed', () {
    tracks.place({'a': -30, 'b': null});
    tracks.place({'a': -30, 'b': null});
    expect(told, hasLength(1));
    expect(told.single.$2, {'trackId': 'a', 'degrees': -30.0});
    told.clear();
    tracks.place({'a': null, 'b': 10});
    tracks.place({'a': null});
    expect(told.map((one) => (one.$1, one.$2['trackId'], one.$2['degrees'])), [
      ('null9PlaceTrack', 'a', null),
      ('null9PlaceTrack', 'b', 10.0),
      ('null9ForgetPlace', 'b', null),
    ]);
  });

  test('tries again when a track is too new', () async {
    isGone = true;
    tracks.place({'a': 20});
    await pumpEventQueue();
    isGone = false;
    told.clear();
    tracks.place({'a': 20});
    expect(told, hasLength(1));
  });

  test('one channel puts everyone back until there are sides again', () async {
    tracks.place({'a': 20});
    speaker = 1;
    await tracks.look();
    expect(tracks.problem.value, PlacingProblem.oneChannel);
    told.clear();
    tracks.place({'a': 20});
    expect(told.single.$2, {'trackId': 'a'});
    speaker = 2;
    await tracks.look();
    expect(tracks.problem.value, isNull);
    told.clear();
    tracks.place({'a': 20});
    expect(told.single.$2['degrees'], 20.0);
  });

  test('says so when voices come without room for sides', () async {
    voice = 1;
    tracks.place({'a': 20});
    await tracks.look();
    expect(tracks.problem.value, PlacingProblem.failed);
  });

  test('an unknown speaker is no problem', () async {
    speaker = 0;
    await tracks.look();
    expect(tracks.problem.value, isNull);
  });

  test('knows that the near ear hears more', () {
    tracks.place({'side': 85, 'middle': 0});
    expect(tracks.louder('side'), closeTo(1.41, 0.01));
    expect(tracks.louder('middle'), closeTo(0.87, 0.01));
    expect(tracks.louder('other'), 1);
  });
}
