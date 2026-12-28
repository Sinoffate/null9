import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/streaming.dart';
import 'package:null9/state/streams.dart';

import '../fake_call_service.dart';
import '../fake_null9_api.dart';

Message _stream(
  int seq, {
  bool isEnded = false,
  int replies = 0,
  String body = 'Hills',
}) => Message(
  id: 'm$seq',
  channelId: 'workshop',
  seq: seq,
  authorId: 'mako',
  authorName: 'Mako',
  body: body,
  nonce: 'n$seq',
  createdAt: DateTime(2026, 12, 27, 12),
  isStream: true,
  streamEndedAt: isEnded ? DateTime(2026, 12, 27, 13) : null,
  replyCount: replies,
);

const _screen = ShareSource(id: '1', name: 'Screen 1', kind: ShareKind.screen);

void main() {
  late FakeNull9Api api;
  late FakeCallService calls;
  late FakeStreaming streaming;
  late Streams streams;
  late List<String> notices;

  setUp(() {
    api = FakeNull9Api();
    calls = FakeCallService();
    streaming = calls.streaming;
    notices = [];
    streams = Streams(
      api,
      calls,
      askForPlace: (_, {required withSound}) async => null,
      onNotice: notices.add,
    );
  });
  tearDown(() => streams.dispose());

  Iterable<String> running() => streams.of('s1')!.running.map((one) => one.id);
  Iterable<String> ended() => streams.of('s1')!.ended.map((one) => one.id);
  Future<Message?> start() => streams.start(
    's1',
    'workshop',
    title: 'My game',
    source: _screen,
    frameRate: 30,
  );

  test('lists what runs and what ended, the newest first', () async {
    api
      ..posted.addAll([
        _stream(1, isEnded: true),
        _stream(2, isEnded: true),
        _stream(3, isEnded: true),
        _stream(4),
      ])
      ..streamPage = 2;
    expect(streams.of('s1'), isNull);
    await streams.load('s1');
    expect(running(), ['m4']);
    expect(ended(), ['m3', 'm2']);
    expect(streams.of('s1')!.hasMore, isTrue);
    await streams.loadOlder('s1');
    expect(ended(), ['m3', 'm2', 'm1']);
    expect(streams.of('s1')!.hasMore, isFalse);
  });

  test('has nothing for a server that is too old, and asks once', () async {
    api.hasNoStreams = true;
    await streams.load('s1');
    expect(streams.of('s1'), isNull);
  });

  test('keeps what came live while the list was on its way', () async {
    api.posted.add(_stream(1));
    final loading = streams.load('s1');
    streams
      ..apply('s1', _stream(1, isEnded: true), isNew: false)
      ..apply('s1', _stream(2), isNew: true);
    await loading;
    expect(running(), ['m2']);
    expect(ended(), ['m1']);
  });

  test('moves a stream that ends', () async {
    api.posted.add(_stream(1));
    await streams.load('s1');
    streams.apply('s1', _stream(1, isEnded: true), isNew: false);
    expect(running(), isEmpty);
    expect(ended(), ['m1']);
  });

  test('knows its own, and tells the server when it ends', () async {
    await streams.load('s1');
    final made = await start();
    expect(running(), [made!.id]);
    expect(streams.isOnThisDevice(made), isTrue);
    await streams.stop(made);
    await pumpEventQueue();
    expect(api.log, contains('end ${made.id}'));
    expect(notices, isEmpty);
  });

  test('says why its own ended by itself', () async {
    final made = await start();
    streaming.state.value = const StreamState(notice: 'It broke.');
    await pumpEventQueue();
    expect(notices, ['It broke.']);
    expect(api.log.where((one) => one == 'end ${made!.id}'), hasLength(1));
  });

  test('has a share in a call too, until that is over', () async {
    await streams.load('s1');
    final shared = (await streams.beginInCall('s1', 'workshop'))!;
    expect(running(), [shared.id]);
    final message = streams.find(shared.id)!;
    expect(streamTitle(message), "${message.authorName}'s stream");
    expect(streams.isOnThisDevice(message), isTrue);

    // The call ends it, and says so.
    await streams.stop(message);
    expect(calls.stopShareCount, 1);
    expect(streaming.stops, 0);
    expect(api.log, isNot(contains('end ${shared.id}')));
    shared.end();
    expect(streams.isOnThisDevice(message), isFalse);
    expect(api.log, contains('end ${shared.id}'));
  });

  test('a share in a call does without when the server refuses', () async {
    api.failure = const ApiException(ApiProblem.notFound, 'Not there.');
    expect(await streams.beginInCall('s1', 'workshop'), isNull);
  });

  test('ends one of another device through the server', () async {
    await streams.stop(_stream(1));
    expect(api.log, contains('end m1'));
    expect(streaming.stops, 0);
  });

  test('begins nothing when the person chooses nothing', () async {
    streaming.choosesNothing = true;
    expect(await start(), isNull);
    expect(api.posted, isEmpty);
  });

  test('says what the server says when it refuses', () async {
    api.failure = const ApiException(ApiProblem.forbidden, 'Not there.');
    await expectLater(
      start(),
      throwsA(
        isA<CallException>().having(
          (one) => one.message,
          'message',
          'Not there.',
        ),
      ),
    );
    expect(streaming.state.value.isOn, isFalse);
  });

  test('starts nothing on a server without keys for streams', () async {
    api.serverKey = null;
    await expectLater(start(), throwsA(isA<CallException>()));
    await pumpEventQueue();
    expect(api.log.last, startsWith('end '));
  });

  test('names a stream without a title after its sender', () {
    expect(streamTitle(_stream(1, body: '')), "Mako's stream");
  });
}
