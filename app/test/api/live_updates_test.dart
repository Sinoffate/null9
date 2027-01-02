import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/live_updates.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/api/server_address.dart';

import '../fake_live.dart';

void main() {
  late FakeLive server;
  late LiveUpdates live;
  late List<LiveUpdate> updates;
  late Map<String, int> cursors;
  var signedOut = 0;
  var deleted = 0;

  setUp(() {
    server = FakeLive();
    updates = [];
    cursors = {'s1': 5};
    signedOut = deleted = 0;
    live = LiveUpdates(
      connect: server.connect,
      cursors: () => cursors,
      onUpdate: updates.add,
      onSignedOut: () => signedOut++,
      onAccountDeleted: () => deleted++,
    );
  });

  // testWidgets gives control over time.
  testWidgets('resumes from the cursors and passes updates on', (tester) async {
    live.start();
    await tester.pump();
    expect(server.socket.sent, [
      {
        'type': 'resume',
        'cursors': {'s1': 5},
        'knows_guests': true,
      },
    ]);
    expect(live.status.value.isConnected, isFalse);
    server.ready({'s1': 6});
    server.event('channels_changed', 7);
    server.push({'type': 'something_new'});
    server.push({'type': 'removed', 'server_id': 's1'});
    await tester.pump();
    expect(live.status.value.isConnected, isTrue);
    expect(updates, [isA<LiveReady>(), isA<LiveEvent>(), isA<LiveRemoved>()]);
    live.stop();
  });

  testWidgets('connects again at once in another network', (tester) async {
    live.networkChanged();
    expect(server.attempts, 0);
    live.start();
    await tester.pump();
    server.ready({'s1': 6});
    await tester.pump();
    final old = server.socket;
    live.networkChanged();
    // Whatever is sent before the next connection is lost.
    expect(live.status.value.isConnected, isFalse);
    expect(live.status.value.retryAt, isNull);
    await tester.pump();
    expect(server.attempts, 2);
    expect(server.socket, isNot(old));
    server.ready({'s1': 6});
    await tester.pump();
    expect(live.status.value.isConnected, isTrue);
    live
      ..stop()
      ..networkChanged();
    await tester.pump();
    expect(server.attempts, 2);
  });

  testWidgets('connects again with new cursors, waiting longer each time', (
    tester,
  ) async {
    live.start();
    await tester.pump();
    server.ready();
    await tester.pump();
    cursors = {'s1': 9};
    server
      ..failure = ApiException.offline
      ..drop(1012);
    await tester.pump();
    expect(live.status.value.isConnected, isFalse);
    expect(live.status.value.retryAt, isNotNull);
    await tester.pump(const Duration(seconds: 60));
    final early = server.attempts;
    expect(early, inInclusiveRange(4, 12));
    await tester.pump(const Duration(seconds: 60));
    expect(server.attempts - early, inInclusiveRange(1, 4));
    server.failure = null;
    await tester.pump(const Duration(seconds: 40));
    expect((server.socket.sent.single! as Map)['cursors'], {'s1': 9});
    live.stop();
  });

  testWidgets('treats something unreadable as a lost connection', (
    tester,
  ) async {
    live.start();
    await tester.pump();
    server.push({'type': 'event'});
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(server.sockets.first.isClosed, isTrue);
    expect(server.sockets, hasLength(2));
    live.stop();
  });

  testWidgets('hears all counters of a channel at once', (tester) async {
    live.start();
    await tester.pump();
    server.ready();
    server.push({
      'type': 'counters',
      'server_id': 's1',
      'channel_id': 'c',
      'counters': [
        {
          'id': 'd',
          'name': 'Deaths',
          'number': 5,
          'changed_by': null,
          'changed_by_name': null,
          'can_undo': false,
        },
      ],
    });
    await tester.pump();
    final news = updates.last as LiveCounters;
    expect(news.serverId, 's1');
    expect(news.channelId, 'c');
    expect(news.counters, const [Counter(id: 'd', name: 'Deaths', number: 5)]);
    live.stop();
  });

  testWidgets('passes call messages both ways', (tester) async {
    live.start();
    await tester.pump();
    live.send({'type': 'call_leave'});
    expect(server.socket.sent, hasLength(1), reason: 'not ready yet');
    server.ready();
    server.push({'type': 'call_wait', 'channel_id': 'c', 'more': 1});
    await tester.pump();
    expect((updates.last as LiveCall).message, {
      'type': 'call_wait',
      'channel_id': 'c',
      'more': 1,
    });
    live.send({'type': 'call_leave'});
    expect(server.socket.sent.last, {'type': 'call_leave'});
    server.push({'type': 'whisper_ended', 'group_id': 'g', 'reason': 'over'});
    await tester.pump();
    expect((updates.last as LiveCall).message['group_id'], 'g');
    server.drop();
    await tester.pump();
    live.send({'type': 'call_leave'});
    expect(server.socket.sent, hasLength(2));
    live.stop();
    live.send({'type': 'call_leave'});
  });

  testWidgets('knows what is about watching, and what there is to watch', (
    tester,
  ) async {
    live.start();
    await tester.pump();
    server.ready();
    server.push({'type': 'watch_started', 'group_id': 'g'});
    await tester.pump();
    expect((updates.last as LiveWatch).message['group_id'], 'g');
    server.push({
      'type': 'presence',
      'server_id': 's',
      'online': ['ann', 'ben'],
      'calls': {
        'c': {
          'ann': {
            'sharing_screen': true,
            'watch_groups': ['g', 'h'],
            'terminals': ['t'],
          },
          'ben': <String, Object?>{},
        },
      },
      'streams': {
        'c': {
          'm1': {'user_id': 'cleo', 'watch_group': 'i'},
        },
      },
      'boards': {
        'c': {'id': 'b1', 'name': 'Raid plan'},
      },
      'lines': {
        'c': {'text': 'Last round', 'user_id': 'ben'},
      },
      'timers': {
        'c': {
          'by': 'ben',
          'started_at': 1767000000000,
          'round_seconds': 900,
          'break_seconds': 0,
          'rounds': 1,
        },
      },
    });
    await tester.pump();
    final timer = (updates.last as LivePresence).timers['c']!;
    expect((timer.by, timer.plan.round), ('ben', const Duration(minutes: 15)));
    expect(timer.isStopped, isFalse);
    expect((updates.last as LivePresence).streams, {
      'c': {'m1': (userId: 'cleo', watchGroup: 'i')},
    });
    expect((updates.last as LivePresence).boards, {
      'c': (id: 'b1', name: 'Raid plan'),
    });
    expect((updates.last as LivePresence).lines, {
      'c': (text: 'Last round', userId: 'ben'),
    });
    final calls = (updates.last as LivePresence).calls['c']!;
    expect(calls['ann']!.watchGroups, ['g', 'h']);
    expect(calls['ann']!.terminals, ['t']);
    expect(calls['ben']!.watchGroups, isEmpty);
    expect(calls['ben']!.terminals, isEmpty);
    // So that the app notices another share by the same person.
    expect(calls['ann'], isNot(const Caller(isSharing: true)));
    live.stop();
  });

  testWidgets('drops a connection that sends too much at once', (tester) async {
    live.start();
    await tester.pump();
    server.ready();
    server.push({'type': 'call_wait', 'channel_id': 'x' * (256 * 1024)});
    await tester.pump();
    expect(server.socket.isClosed, isTrue);
    expect(updates, [isA<LiveReady>()]);
    live.stop();
  });

  testWidgets('tries at once when asked', (tester) async {
    server.failure = ApiException.offline;
    live.start();
    await tester.pump();
    server.failure = null;
    live.tryNow();
    await tester.pump();
    expect(server.sockets, hasLength(1));
    live.stop();
  });

  testWidgets('stops when the session has ended', (tester) async {
    live.start();
    await tester.pump();
    server.drop(4001);
    await tester.pump(const Duration(minutes: 2));
    expect(signedOut, 1);
    expect(server.attempts, 1);
  });

  testWidgets('stops when the account was deleted', (tester) async {
    live.start();
    await tester.pump();
    server.drop(4002);
    await tester.pump(const Duration(minutes: 2));
    expect((deleted, signedOut), (1, 0));
    expect(server.attempts, 1);
  });

  testWidgets('stops when the server refuses the token', (tester) async {
    server.failure = const ApiException(ApiProblem.signedOut, 'Signed out.');
    live.start();
    await tester.pump(const Duration(minutes: 2));
    expect(signedOut, 1);
    expect(server.attempts, 1);
  });

  testWidgets('does nothing after it was stopped', (tester) async {
    live.start();
    await tester.pump();
    live.stop();
    await tester.pump(const Duration(minutes: 2));
    expect(server.attempts, 1);
    expect(server.socket.isClosed, isTrue);
    expect(updates, isEmpty);
  });

  group('over the network', () {
    late HttpServer network;
    late ServerAddress address;

    setUp(() async {
      HttpOverrides.global = null;
      network = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      address = ServerAddress.parse('http://127.0.0.1:${network.port}');
    });

    tearDown(() => network.close(force: true));

    test('sending on a connection that is closing does no harm', () async {
      network.transform(WebSocketTransformer()).listen((socket) {
        socket.listen((_) {});
      });
      final socket = await connectBoard(address, 'token', 'b');
      socket
        ..close()
        ..send('too late');
    });

    test(
      'knows a whiteboard that is closed from a server that is away',
      () async {
        var status = HttpStatus.notFound;
        network.listen((request) {
          expect(request.uri.path, '/api/v1/boards/b/live');
          request.response.statusCode = status;
          request.response.close();
        });
        Future<void> fails(ApiProblem problem) => expectLater(
          connectBoard(address, 'token', 'b'),
          throwsA(isA<ApiException>().having((e) => e.problem, '', problem)),
        );
        await fails(ApiProblem.notFound);
        status = HttpStatus.conflict;
        await fails(ApiProblem.notFound);
        status = HttpStatus.unauthorized;
        await fails(ApiProblem.signedOut);
        status = HttpStatus.badGateway;
        await fails(ApiProblem.offline);
      },
    );
  });
}
