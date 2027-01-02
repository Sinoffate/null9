import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/kept_streams.dart';
import 'package:null9/call/watch_agreement.dart';

import 'fake_keep_library.dart';

class _Watch extends Fake implements Watch {}

void main() {
  late FakeKeepLibrary library;
  late KeptStreams kept;
  late int looks;
  final watch = _Watch();

  KeptTrack picture(String id, {Object? track, String keys = 'watch:a'}) =>
      KeptTrack(WatchTrack.picture, keyName: keys, id: id, track: track ?? id);
  KeptTrack sound(String id) =>
      KeptTrack(WatchTrack.sound, keyName: 'watch-sound:a', id: id, track: id);

  setUp(() {
    library = FakeKeepLibrary();
    looks = 0;
    kept = KeptStreams(library, () => looks++);
  });
  tearDown(() => kept.keep(const {}));

  test('never takes a voice', () {
    for (final (kind, keys) in [
      // The sharer's voice, under its own name and under that of the sound.
      (WatchTrack.voice, 'watch-voice:a'),
      (WatchTrack.voice, 'watch-sound:a'),
      (WatchTrack.sound, 'watch-voice:a'),
      (WatchTrack.picture, 'watch-voice:a'),
      // A person in the call, a whisper, a soundboard and a camera.
      for (final keys in ['ben:1', 'whisper:a', 'ben:1/sound', 'ben:1/camera'])
        for (final kind in WatchTrack.values) (kind, keys),
      // Each only as what it is.
      (WatchTrack.sound, 'watch:a'),
      (WatchTrack.picture, 'watch-sound:a'),
    ]) {
      expect(
        () => KeptTrack(kind, keyName: keys, id: 'x', track: 'x'),
        throwsArgumentError,
        reason: '$kind $keys',
      );
    }
  });

  test('keeps the picture, and the sound once it comes', () {
    kept.keep({watch: (picture: picture('p'), sound: null)});
    expect(library.news, ['take 1 p']);
    kept.keep({watch: (picture: picture('p'), sound: sound('s'))});
    expect(library.news, ['take 1 s']);
    kept.keep({watch: (picture: picture('p'), sound: sound('s'))});
    expect(library.news, isEmpty);
    expect(kept.read(watch)!.bytes, 1);
  });

  test('empties at once when the share may not be shown any more', () {
    kept.keep({watch: (picture: picture('p'), sound: sound('s'))});
    library.news;
    kept.keep(const {});
    expect(library.news, ['stop 1', 'forget 1']);
    expect(kept.read(watch), isNull);
  });

  test('empties at once when either track is closed, and only then', () {
    for (final closed in ['p', 's']) {
      kept.keep({watch: (picture: picture('p'), sound: sound('s'))});
      library.news;
      kept.trackClosed('other');
      expect(library.news, isEmpty);
      kept.trackClosed(closed);
      expect(library.news.map((one) => one.split(' ').first), [
        'stop',
        'forget',
      ]);
    }
  });

  test('never goes on in the same buffer with another track', () {
    final first = (picture: picture('p'), sound: sound('s'));
    for (final next in [
      (picture: picture('q'), sound: sound('s')),
      // The same name, but another track, or other keys.
      (picture: picture('p', track: Object()), sound: sound('s')),
      (picture: picture('p', keys: 'watch:b'), sound: sound('s')),
      (picture: picture('p'), sound: sound('t')),
      (picture: picture('p'), sound: null),
    ]) {
      kept.keep({watch: first});
      final before = kept.read(watch)!.bytes;
      library.news;
      kept.keep({watch: next});
      expect(library.news.take(2), ['stop $before', 'forget $before']);
      expect(kept.read(watch)!.bytes, before + 1);
      kept.keep(const {});
    }
  });

  test('keeps several apart', () {
    final other = _Watch();
    kept
      ..keep({
        watch: (picture: picture('p'), sound: null),
        other: (picture: picture('q'), sound: null),
      })
      ..keep({other: (picture: picture('q'), sound: null)});
    expect(library.news, ['take 1 p', 'take 2 q', 'stop 1', 'forget 1']);
    expect(kept.read(other)!.bytes, 2);
  });

  testWidgets('looks every second, until nothing is kept', (tester) async {
    await tester.pump(const Duration(seconds: 5));
    expect(looks, 0);
    kept.keep({watch: (picture: picture('p'), sound: null)});
    library.news;
    await tester.pump(const Duration(seconds: 2));
    expect(looks, 2);
    expect(library.news, ['look 1', 'look 1']);
    kept.trackClosed('p');
    library.news;
    await tester.pump(const Duration(seconds: 5));
    expect(looks, 2);
    expect(library.news, isEmpty);
  });

  testWidgets('tries again when a track is too new', (tester) async {
    library.refuses = true;
    final tracks = {watch: (picture: picture('p'), sound: null)};
    kept.keep(tracks);
    await tester.pump();
    expect(library.news, ['take 1 p', 'stop 1', 'forget 1']);
    library.refuses = false;
    await tester.pump(const Duration(seconds: 1));
    expect(looks, 1);
    kept.keep(tracks);
    expect(library.news, ['take 2 p']);
    kept.keep(const {});
  });

  test('keeps nothing where the library can not', () {
    library.works = false;
    final tracks = {watch: (picture: picture('p'), sound: sound('s'))};
    kept.keep(tracks);
    expect(library.news, isEmpty);
    expect(kept.read(watch), isNull);
    KeptStreams(null, () {}).keep(tracks);
  });
}
