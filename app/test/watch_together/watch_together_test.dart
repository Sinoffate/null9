import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/live_updates.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/watch_together/shared_video.dart';
import 'package:null9/watch_together/watch_together.dart';
import 'package:null9/watch_together/youtube_link.dart';

import '../fake_null9_api.dart';

final _noon = DateTime.utc(2026, 12, 30, 12);

Json _json({
  bool playing = true,
  Object position = 95000,
  Object? movedAt,
  String youtubeId = 'dQw4w9WgXcQ',
  int revision = 2,
}) => {
  'type': 'video',
  'video_id': 'film',
  'channel_id': 'workshop',
  'started_by': 'mako',
  'youtube_id': youtubeId,
  'viewers_control': true,
  'playing': playing,
  'position_ms': position,
  'moved_at': movedAt ?? _noon.millisecondsSinceEpoch,
  'revision': revision,
  'changed_by': 'mako',
  'viewers': ['ann', 'mako'],
};

void main() {
  group('The link to a video', () {
    test('gives its id and the moment', () {
      for (final (link, seconds) in [
        ('https://www.youtube.com/watch?v=dQw4w9WgXcQ', 0),
        ('youtube.com/watch?v=dQw4w9WgXcQ&list=abc', 0),
        (' https://youtu.be/dQw4w9WgXcQ?si=abc&t=95 ', 95),
        ('https://m.youtube.com/watch?t=1h2m3s&v=dQw4w9WgXcQ', 3723),
        ('https://music.youtube.com/watch?v=dQw4w9WgXcQ&t=95s', 95),
        ('https://www.youtube.com/shorts/dQw4w9WgXcQ', 0),
        ('https://www.youtube.com/live/dQw4w9WgXcQ?t=2m', 120),
        ('https://www.youtube.com/embed/dQw4w9WgXcQ?start=7', 7),
        ('https://youtu.be/dQw4w9WgXcQ?t=soon', 0),
        ('https://youtu.be/dQw4w9WgXcQ?t=99999h', 0),
      ]) {
        expect(readYoutubeLink(link), (
          id: 'dQw4w9WgXcQ',
          start: Duration(seconds: seconds),
        ), reason: link);
      }
    });

    test('is nothing else', () {
      for (final link in [
        '',
        'dQw4w9WgXcQ',
        'https://example.org/watch?v=dQw4w9WgXcQ',
        'https://youtube.com.example.org/watch?v=dQw4w9WgXcQ',
        'https://www.youtube.com/watch?v=dQw4w9WgX/Q',
        'https://www.youtube.com/watch?v=dQw4w9WgXcQQ',
        'https://www.youtube.com/watch',
        'https://www.youtube.com/@someone',
        'https://youtu.be/',
        'https://youtu.be/%ff',
        'https://youtu.be/dQw4w9WgXcQ?t=%ff',
        'javascript://youtu.be/dQw4w9WgXcQ',
        'https://[',
      ]) {
        expect(readYoutubeLink(link), null, reason: link);
      }
    });

    test('leads back to the same moment', () {
      expect(
        '${youtubePage('dQw4w9WgXcQ', const Duration(seconds: 95))}',
        'https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=95s',
      );
    });
  });

  test('What the server says about a video is checked', () {
    expect(SharedVideo.read(_json())!.position, const Duration(seconds: 95));
    for (final wrong in [
      _json(position: -1),
      _json(position: 24 * 60 * 60 * 1000 + 1),
      _json(position: 1.5),
      _json(movedAt: -1),
      _json(movedAt: 9007199254740991),
      _json(youtubeId: 'dQw4w9WgX?Q'),
      _json(youtubeId: 'dQw4w9WgXcQ\n'),
      _json()..remove('viewers'),
    ]) {
      expect(SharedVideo.read(wrong), null);
      expect(LiveUpdate.read(wrong), null);
    }
  });

  group('Watching', () {
    late FakeNull9Api api;
    late List<Json> sent;
    late WatchTogether videos;

    /// The server's clock, and how far this device's is off.
    late DateTime serverTime;
    const off = Duration(minutes: -1);

    void hear(Json json) =>
        videos.onNews(LiveUpdate.read(json)! as LiveVideoNews);

    void answer(int number) => hear({
      'type': 'video_clock',
      'sent': number,
      'now': serverTime.millisecondsSinceEpoch,
    });

    List<int> questions() => [
      for (final one in sent)
        if (one['type'] == 'video_clock') one['sent'] as int,
    ];

    setUp(() {
      api = FakeNull9Api();
      sent = [];
      serverTime = _noon.add(const Duration(seconds: 10));
      videos = WatchTogether(
        api,
        send: sent.add,
        time: () => serverTime.add(off),
      );
    });
    tearDown(() => videos.dispose());

    test('follows the server, also with a wrong clock here', () {
      fakeAsync((async) {
        videos.watch('film');
        expect(sent.first, {'type': 'video_watch', 'video_id': 'film'});
        hear(_json());
        // It would be wrong by a minute.
        expect(videos.position, null);

        serverTime = serverTime.add(const Duration(milliseconds: 100));
        answer(questions().last);
        // Half of the way took 50 ms.
        expect(
          videos.position,
          const Duration(seconds: 105, milliseconds: 150),
        );

        // A slower answer says less.
        async.elapse(const Duration(milliseconds: 300));
        serverTime = serverTime.add(const Duration(seconds: 2));
        answer(questions().last);
        expect(
          videos.position,
          const Duration(seconds: 107, milliseconds: 150),
        );
        async.elapse(const Duration(seconds: 2));
        expect(questions(), hasLength(5));
        async.elapse(const Duration(minutes: 1));
        expect(questions().length, greaterThan(5));
        videos.leave('film');
        final before = sent.length;
        async.elapse(const Duration(minutes: 5));
        expect(sent, hasLength(before));
      });
    });

    test('ignores other videos and older news', () {
      videos.watch('film');
      hear(_json(playing: false, revision: 5, position: 7000));
      hear(_json(revision: 4));
      hear(_json(revision: 9)..['video_id'] = 'other');
      expect(videos.video!.revision, 5);
      expect(videos.position, const Duration(seconds: 7));
    });

    test('says what someone did', () {
      videos.watch('film');
      hear(_json(playing: false, revision: 1));
      expect(videos.lastChange, null);
      hear(_json(movedAt: 1, revision: 2));
      expect(videos.lastChange, VideoChange.played);
      // Who may control it says nothing about that.
      hear(_json(movedAt: 1, revision: 3)..['viewers_control'] = false);
      expect(videos.lastChange, VideoChange.played);
      hear(_json(movedAt: 2, position: 5, revision: 4));
      expect(videos.lastChange, VideoChange.skipped);
      hear(_json(movedAt: 3, playing: false, revision: 5));
      expect(videos.lastChange, VideoChange.paused);
    });

    test('pauses once when two people press pause', () async {
      videos.watch('film');
      hear(_json());
      answer(questions().last);
      // Someone else paused, and this device doesn't know yet.
      final paused = SharedVideo.read(_json(playing: false, revision: 3))!;
      api.videoList['film'] = paused;
      await videos.pause();
      expect(api.log, ['pause film at 105 s', 'video film']);
      expect(videos.video, paused);
      expect(videos.isChanging, false);
    });

    test('never skips to before the beginning', () async {
      videos.watch('film');
      hear(_json(playing: false, position: 4000));
      api.videoList['film'] = videos.video!;
      await videos.skip(const Duration(seconds: -10));
      expect(api.log, ['pause film at 0 s']);
      expect(videos.position, Duration.zero);
    });

    test('passes other refusals on', () async {
      videos.watch('film');
      hear(_json(playing: false));
      api.failure = const ApiException(ApiProblem.forbidden, 'No.');
      await expectLater(videos.play(), throwsA(isA<ApiException>()));
      expect(videos.isChanging, false);
    });

    test('goes on after a lost connection, and ends when the server says', () {
      videos.reconnected();
      expect(sent, isEmpty);
      videos.watch('film');
      sent.clear();
      videos.reconnected();
      expect(sent.first, {'type': 'video_watch', 'video_id': 'film'});
      hear({'type': 'video_closed', 'video_id': 'other', 'reason': 'over'});
      expect(videos.watchedId, 'film');
      hear({'type': 'video_closed', 'video_id': 'film', 'reason': 'over'});
      expect(videos.watchedId, null);
      expect(videos.ended, (id: 'film', why: VideoEnd.over));
    });
  });
}
