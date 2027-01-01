import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/stream_log/stream_count.dart';
import 'package:null9/stream_log/stream_summary.dart';

final _start = DateTime(2027, 1, 1, 21);

void main() {
  late StreamCount count;
  late DateTime now;

  setUp(() {
    now = _start;
    count = StreamCount(_start);
  });

  /// Lets [time] pass, with a look every two seconds.
  void go(
    Duration time, {
    PictureTrouble? trouble,
    PictureTrouble? Function(int look)? troubles,
  }) {
    for (var look = 0; look < time.inSeconds ~/ 2; look++) {
      now = now.add(const Duration(seconds: 2));
      count.look(now, troubles == null ? trouble : troubles(look));
    }
  }

  StreamSummary end({NoPicture? why}) =>
      count.end(now, id: 's', channelId: 'c', title: 'Hills', noPicture: why);

  test('the viewers fit a list kept by hand', () {
    count
      ..see(['mako'])
      ..see(['mako', 'dax', 'dax'])
      ..see(['dax'])
      ..see([])
      // They were there before.
      ..see(['mako'])
      ..see(['ivy', 'mako']);
    final summary = end();
    expect(summary.mostViewers, 2);
    expect(summary.allViewers, 3);
  });

  test('nobody is named in what is kept', () {
    count.see(['mako', 'dax']);
    go(const Duration(minutes: 1), trouble: PictureTrouble.slowConnection);
    final text = jsonEncode(end());
    expect(text, isNot(contains('mako')));
    expect(text, isNot(contains('dax')));
  });

  test('names the minutes of a slow connection', () {
    go(const Duration(minutes: 14));
    go(const Duration(minutes: 2), trouble: PictureTrouble.slowConnection);
    go(const Duration(minutes: 44));
    final summary = end();
    expect(summary.length, const Duration(hours: 1));
    final picture = summary.picture!;
    expect(picture.sent, const Duration(hours: 1));
    expect(picture.rough, const Duration(minutes: 2));
    final time = picture.times.single;
    expect(time.trouble, PictureTrouble.slowConnection);
    expect(time.from, DateTime(2027, 1, 1, 21, 14));
    expect(time.length, const Duration(minutes: 2));
  });

  test('tells the computer from the connection', () {
    go(const Duration(minutes: 3));
    go(const Duration(minutes: 1), trouble: PictureTrouble.slowDevice);
    go(const Duration(minutes: 3), trouble: PictureTrouble.slowConnection);
    final picture = end().picture!;
    expect(
      [for (final time in picture.times) (time.trouble, time.length.inMinutes)],
      [(PictureTrouble.slowDevice, 1), (PictureTrouble.slowConnection, 3)],
    );
    expect(picture.rough, const Duration(minutes: 4));
  });

  test('two reasons at the same time count once', () {
    go(const Duration(minutes: 1));
    go(
      const Duration(minutes: 2),
      troubles: (look) => look.isEven
          ? PictureTrouble.slowDevice
          : PictureTrouble.slowConnection,
    );
    final picture = end().picture!;
    expect(picture.times, hasLength(2));
    expect(picture.rough, const Duration(minutes: 2));
  });

  test('a short dip is no trouble, and one with a short rest is one', () {
    go(const Duration(minutes: 1));
    go(const Duration(seconds: 6), trouble: PictureTrouble.loss);
    go(const Duration(minutes: 1));
    expect(end().picture!.times, isEmpty);
    go(const Duration(seconds: 20), trouble: PictureTrouble.loss);
    go(const Duration(seconds: 8));
    go(const Duration(seconds: 20), trouble: PictureTrouble.loss);
    expect(end().picture!.times.single.length, const Duration(seconds: 48));
  });

  test('the picture may take a moment to get sharp for the first viewer', () {
    go(const Duration(seconds: 20), trouble: PictureTrouble.slowConnection);
    go(const Duration(minutes: 1));
    expect(end().picture!.times, isEmpty);
  });

  test('but a stream that never gets there has trouble from the start', () {
    go(const Duration(minutes: 1), trouble: PictureTrouble.slowConnection);
    expect(end().picture!.times.single.from, _start);
  });

  test('time without a look, such as without viewers, does not count', () {
    go(const Duration(minutes: 10));
    now = now.add(const Duration(minutes: 20));
    go(const Duration(minutes: 10));
    final summary = end();
    expect(summary.length, const Duration(minutes: 40));
    expect(summary.picture!.sent, const Duration(minutes: 20));
  });

  test('a break without viewers ends a trouble', () {
    go(const Duration(minutes: 1));
    go(const Duration(minutes: 1), trouble: PictureTrouble.loss);
    now = now.add(const Duration(minutes: 5));
    go(const Duration(minutes: 1), trouble: PictureTrouble.loss);
    final picture = end().picture!;
    expect(picture.times, hasLength(2));
    expect(picture.rough, const Duration(minutes: 2));
  });

  test('keeps the three longest, in order, and counts the others', () {
    for (final minutes in [1, 5, 3, 7, 2, 6, 4]) {
      go(const Duration(minutes: 1));
      go(Duration(minutes: minutes), trouble: PictureTrouble.slowConnection);
    }
    final picture = end().picture!;
    expect(
      [for (final time in picture.times) time.length.inMinutes],
      [5, 7, 6],
    );
    expect(picture.moreTimes, 4);
    expect(picture.rough, const Duration(minutes: 28));
  });

  test('has no picture where that is not known', () {
    count.see(['mako']);
    final summary = end(why: NoPicture.obs);
    expect(summary.picture, isNull);
    expect(summary.noPicture, NoPicture.obs);
  });

  test('says when nothing could be measured although someone watched', () {
    count.see(['mako']);
    now = now.add(const Duration(minutes: 2));
    expect(end().noPicture, NoPicture.unknown);
  });

  test('a clock that was set back makes no negative length', () {
    now = _start.subtract(const Duration(hours: 1));
    expect(end().length, Duration.zero);
  });

  test('comes back from what is kept', () {
    count.see(['mako']);
    go(const Duration(minutes: 1));
    go(const Duration(minutes: 2), trouble: PictureTrouble.lostConnection);
    final summary = end();
    final json = jsonEncode(summary);
    final back = StreamSummary.fromJson(jsonDecode(json))!;
    expect(jsonEncode(back), json);
    expect(back.title, 'Hills');
    expect(back.startedAt, _start);
    expect(back.picture!.times.single.trouble, PictureTrouble.lostConnection);
    final other = StreamCount(_start).end(
      now,
      id: null,
      channelId: null,
      title: null,
      noPicture: NoPicture.obs,
    );
    expect(
      StreamSummary.fromJson(jsonDecode(jsonEncode(other)))!.noPicture,
      NoPicture.obs,
    );
  });

  test('what makes no sense is left out', () {
    for (final json in [
      null,
      7,
      <String, Object?>{},
      {'from': 'x', 'to': 1, 'most': 1, 'all': 1},
      {'from': 1, 'to': 2, 'most': 1, 'all': 1, 'without': 'nonsense'},
      {'from': 1, 'to': 99999999999999999, 'most': 1, 'all': 1},
      {
        'from': 1,
        'to': 2,
        'most': 1,
        'all': 1,
        'picture': {
          'sent': 1,
          'rough': 0,
          'more': 0,
          'times': [1],
        },
      },
    ]) {
      expect(StreamSummary.fromJson(json), isNull, reason: '$json');
    }
  });
}
