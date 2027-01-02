import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_access.dart';
import 'package:null9/call/call_key_link.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/network_changes.dart';
import 'package:null9/call/voice_sound.dart';
import 'package:null9/state/closed.dart';
import 'package:null9/state/known_devices.dart';
import 'package:null9/state/session.dart';

import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_networks.dart';
import '../fake_null9_api.dart';
import '../fake_secret_store.dart';
import '../fake_voice.dart';
import '../voice_input/fake_microphone.dart';

/// A key store that is locked, or that has lost the key.
void main() {
  late FakeNull9Api api;
  late FakeLive live;
  late FakeCallService calls;
  late FakeTest microphoneTest;
  late Session session;
  final ended = <SessionEnd>[];

  Session make({
    SecretStore? deviceKey,
    SecretStore? list,
    NetworkChanges? networks,
    String address = 'voice.example.org',
    bool Function()? isCallElsewhere,
  }) => Session(
    networks: networks,
    isCallElsewhere: isCallElsewhere,
    knownDevices: KnownDevices(
      list ?? FakeSecretStore(),
      shapesOf: (name) => {name},
    ),
    deviceKey: deviceKey,
    address: ServerAddress.parse(address),
    api: api,
    account: FakeNull9Api.ann,
    connectLive: live.connect,
    voice: voiceFor(calls, test: microphoneTest),
    onEnded: ended.add,
  );

  setUp(() {
    ended.clear();
    api = FakeNull9Api();
    live = FakeLive();
    calls = FakeCallService();
    microphoneTest = FakeTest();
    session = make();
    addTearDown(() => session.dispose());
  });

  Future<void> start() async {
    session.start();
    await pumpEventQueue();
    live.ready({'s1': 100});
    await pumpEventQueue();
  }

  Channel channel(String id) =>
      session.server!.channels.firstWhere((c) => c.id == id);

  test('opens the first server and its first text channel', () async {
    await start();
    expect(session.server!.name, 'nullHybrid');
    expect(session.channel!.id, 'netcode');
    expect(session.timeline!.isLoaded, isTrue);
    expect((live.socket.sent.single! as Map)['cursors'], {'s1': 100});
    expect(session.nameOf(benId), 'Ben');
  });

  group('counters', () {
    const deaths = {
      'id': 'd',
      'name': 'Deaths',
      'number': 5,
      'changed_by': null,
      'changed_by_name': null,
      'can_undo': false,
    };
    Json news(String serverId) => {
      'type': 'counters',
      'server_id': serverId,
      'channel_id': 'netcode',
      'counters': [deaths],
    };

    test('come live, from servers that the person is on', () async {
      await start();
      live.push(news('another'));
      await pumpEventQueue();
      expect(session.counters.of('netcode'), isNull);
      live.push(news('s1'));
      await pumpEventQueue();
      expect(session.counters.of('netcode')!.single.number, 5);
    });

    test('are asked for again after a lost connection', () async {
      await start();
      session.counters.show('netcode');
      await pumpEventQueue();
      api.log.clear();
      live.ready({'s1': 100});
      await pumpEventQueue();
      expect(api.log, contains('counters netcode'));
    });

    test('are asked for again when too much was missed', () async {
      await start();
      session.counters.show('netcode');
      await pumpEventQueue();
      api.log.clear();
      live.push({'type': 'resync', 'server_id': 's1', 'seq': 200});
      await pumpEventQueue();
      expect(api.log, contains('counters netcode'));
    });

    test('go away with their channel', () async {
      await start();
      live.push(news('s1'));
      await pumpEventQueue();
      live.push({'type': 'removed', 'server_id': 's1'});
      await pumpEventQueue();
      expect(session.counters.of('netcode'), isNull);
    });
  });

  test('keeps trying when it starts offline', () async {
    api.failure = ApiException.offline;
    session.start();
    await pumpEventQueue();
    expect(session.problem, ApiException.offline);
    api.failure = null;
    session.tryNow();
    await pumpEventQueue();
    expect(session.problem, isNull);
    expect(session.server, isNotNull);
  });

  group('talking', () {
    CallState inCall({bool isTalking = true, bool isMuted = false}) =>
        CallState(
          phase: CallPhase.inCall,
          people: [
            CallPerson(
              id: 'ann:1',
              name: 'Ann',
              isMe: true,
              isMuted: isMuted,
              isEncrypted: true,
              isTalking: isTalking,
            ),
          ],
        );
    List<Object?> said() => [
      for (final message in live.socket.sent.cast<Json>())
        if (message['type'] == 'talking')
          (message['channel_id'], message['talking']),
    ];

    test('in a call is told to the people outside it', () async {
      await start();
      calls.state.value = inCall();
      expect(said(), isEmpty, reason: 'It is not a call of this server');
      await session.joinCall(channel('workshop'));
      calls.state.value = inCall();
      calls.state.value = inCall();
      expect(said(), [('workshop', true)]);
      calls.state.value = inCall(isMuted: true);
      calls.state.value = inCall(isTalking: false);
      expect(said().skip(1), [('workshop', false)]);
      calls.state.value = inCall();
      await session.leaveCall();
      expect(said().skip(2), [('workshop', true), ('workshop', false)]);
    });

    test('is told again after the connection was lost', () async {
      await start();
      await session.joinCall(channel('workshop'));
      calls.state.value = inCall();
      live.push({
        'type': 'talking',
        'server_id': 's1',
        'channels': {
          'lounge': [benId],
        },
      });
      await pumpEventQueue();
      expect(session.isTalkingIn('lounge', benId), isTrue);
      expect(session.isTalkingIn('workshop', benId), isFalse);
      live.ready({'s1': 100});
      await pumpEventQueue();
      expect(session.isTalkingIn('lounge', benId), isFalse);
      expect(said(), [('workshop', true), ('workshop', true)]);
    });
  });

  group('muting and deafening', () {
    CallState inCall({
      bool isMuted = false,
      bool isDeafened = false,
      bool maySpeak = true,
      List<CallPerson> people = const [],
    }) => CallState(
      phase: CallPhase.inCall,
      isMuted: isMuted,
      isDeafened: isDeafened,
      maySpeak: maySpeak,
      people: people,
    );
    CallPerson ben({
      String device = '1',
      bool isMuted = true,
      bool isConnected = true,
    }) => CallPerson(
      id: '$benId:$device',
      name: 'Ben',
      isMe: false,
      isMuted: isMuted,
      isEncrypted: true,
      isConnected: isConnected,
    );
    List<Object?> said() => [
      for (final message in live.socket.sent.cast<Json>())
        if (message['type'] == 'voice_state')
          (message['channel_id'], message['muted'], message['deafened']),
    ];
    Future<void> hear(String channelId, {bool isDeafened = false}) async {
      live.push({
        'type': 'presence',
        'server_id': 's1',
        'online': ['ann', benId],
        'calls': {
          channelId: {
            benId: {'self_muted': true, 'deafened': isDeafened},
          },
        },
      });
      await pumpEventQueue();
    }

    test('an open whiteboard is known until it closes', () async {
      await start();
      var changes = 0;
      session.addListener(() => changes++);
      Future<void> hearOf(Json boards) async {
        live.push({
          'type': 'presence',
          'server_id': 's1',
          'online': ['ann'],
          'calls': <String, Object>{},
          'boards': boards,
        });
        await pumpEventQueue();
      }

      await hearOf({
        'workshop': {'id': 'b1', 'name': 'Raid plan'},
      });
      expect(session.boardOf('workshop'), (id: 'b1', name: 'Raid plan'));
      expect(changes, 1);
      await hearOf({
        'workshop': {'id': 'b1', 'name': 'Boss'},
      });
      expect(session.boardOf('workshop')!.name, 'Boss');
      expect(changes, 2);
      await hearOf({});
      expect(session.boardOf('workshop'), isNull);
      expect(changes, 3);
    });

    test('is told to others, only when it changes', () async {
      await start();
      calls.state.value = inCall(isMuted: true);
      expect(said(), isEmpty, reason: 'It is not a call of this server');
      await session.joinCall(channel('workshop'));
      calls.state.value = inCall();
      final before = said().length;
      calls.state.value = inCall(isMuted: true);
      calls.state.value = inCall(isMuted: true, people: [ben()]);
      calls.state.value = inCall(isMuted: true, isDeafened: true);
      await session.leaveCall();
      expect(said().skip(before), [
        ('workshop', true, false),
        ('workshop', true, true),
        ('workshop', false, false),
      ]);
    });

    test('is told again after the connection was lost', () async {
      await start();
      await session.joinCall(channel('workshop'));
      calls.state.value = inCall(isMuted: true);
      live.ready({'s1': 100});
      await pumpEventQueue();
      expect(said().skip(said().length - 2), [
        ('workshop', true, false),
        ('workshop', true, false),
      ]);
    });

    test('counts as muted for someone who may only listen', () async {
      await start();
      await session.joinCall(channel('workshop'));
      calls.state.value = inCall(maySpeak: false);
      expect(said().last, ('workshop', true, false));
    });

    test('of others comes from the server outside their call', () async {
      await start();
      expect(session.closedIn('lounge', benId), Closed.nothing);
      await hear('lounge');
      expect(session.closedIn('lounge', benId), Closed.microphone);
      await hear('lounge', isDeafened: true);
      expect(session.closedIn('lounge', benId), Closed.everything);
    });

    test('of others in the own call goes by their microphone', () async {
      await start();
      await session.joinCall(channel('workshop'));
      await hear('workshop', isDeafened: true);
      Closed closed(List<CallPerson> people) {
        calls.state.value = inCall(people: people);
        return session.closedIn('workshop', benId);
      }

      expect(closed([ben()]), Closed.everything);
      // The server is late, or wrong.
      expect(closed([ben(isMuted: false)]), Closed.nothing);
      // One of their two devices can still be heard.
      expect(closed([ben(), ben(device: '2', isMuted: false)]), Closed.nothing);
      // Nobody knows about the microphone of someone who is not connected.
      expect(closed([ben(isConnected: false)]), Closed.nothing);
      expect(closed([]), Closed.nothing);
    });

    test('of this person shows at once in their own call', () async {
      await start();
      await session.joinCall(channel('workshop'));
      const me = CallPerson(
        id: 'ann:1',
        name: 'Ann',
        isMe: true,
        isMuted: true,
        isEncrypted: true,
      );
      calls.state.value = inCall(isMuted: true, people: [me]);
      expect(session.closedIn('workshop', 'ann'), Closed.microphone);
      calls.state.value = inCall(isMuted: true, isDeafened: true, people: [me]);
      expect(session.closedIn('workshop', 'ann'), Closed.everything);
    });
  });

  test('says when the notification settings may have changed', () async {
    var changes = 0;
    session.notificationChanges.listen((_) => changes++);
    await start();
    expect(changes, 1);
    live.push({'type': 'notifications_changed'});
    await pumpEventQueue();
    expect(changes, 2);
  });

  group('a stream', () {
    Message stream({DateTime? ended}) => Message(
      id: 'hills',
      channelId: 'workshop',
      seq: 101,
      authorId: benId,
      authorName: 'Ben',
      body: 'Hills',
      nonce: 'n',
      createdAt: DateTime(2026, 12, 27),
      isStream: true,
      streamEndedAt: ended,
    );

    test('tells nobody that it started, and stands in the list', () async {
      await start();
      final arrived = <String>[];
      session.arrivals.listen((one) => arrived.add(one.message.id));
      live.event('message_created', 101, message: stream());
      await pumpEventQueue();
      expect(arrived, isEmpty);
      expect(channel('workshop').unread, 0);
      expect(session.streams.of('s1')!.running.single.id, 'hills');
    });

    test('opens with its chat, also from an answer in it', () async {
      await start();
      api.posted.add(stream());
      live.event('message_created', 101, message: stream());
      final reply = api.post('workshop', 'Nice', root: 'hills');
      await pumpEventQueue();
      expect((await session.streamOf(reply))!.id, 'hills');
      expect(await session.streamOf(api.post('netcode', 'hi')), isNull);
      session.openStream(stream());
      await pumpEventQueue();
      expect(session.thread!.messages.single.body, 'Nice');
      session.leaveStream('other');
      expect(session.thread, isNotNull);
      session.leaveStream('hills');
      expect(session.thread, isNull);
    });
  });

  group('unread', () {
    test('counts live messages in other channels, and mentions', () async {
      await start();
      for (final body in ['a', 'hi <@ann>']) {
        final message = api.post('releases', body);
        live.event('message_created', message.seq, message: message);
      }
      await pumpEventQueue();
      expect(channel('releases').unread, 2);
      expect(channel('releases').mentions, 1);
    });

    test('leaves out your own messages, replies and repeats', () async {
      await start();
      final mine = api.post('releases', 'mine', by: 'ann');
      final root = api.post('releases', 'root');
      final reply = api.post('releases', 'reply', root: root.id);
      for (final message in [mine, root, root, reply]) {
        live.event('message_created', message.seq, message: message);
      }
      await pumpEventQueue();
      expect(channel('releases').unread, 1);
    });

    test('keeps what arrives while the server is loading again', () async {
      await start();
      final hold = api.holdServers = Completer();
      live.event('channels_changed', 101);
      await pumpEventQueue();
      final message = api.post('releases', 'hello');
      live.event('message_created', message.seq + 1, message: message);
      await pumpEventQueue();
      hold.complete();
      await pumpEventQueue();
      expect(channel('releases').unread, 1);
    });

    test('stays clear when a message was read before its update', () async {
      final message = api.post('netcode', 'hello');
      await start();
      session.markRead(session.timeline!);
      live.event('message_created', message.seq, message: message);
      await pumpEventQueue();
      expect(channel('netcode').unread, 0);
    });

    test('is loaded again after a lost connection', () async {
      await start();
      live.drop();
      await pumpEventQueue();
      api.log.clear();
      session.tryNow();
      await pumpEventQueue();
      live.ready({'s1': 100});
      await pumpEventQueue();
      expect(api.log, contains('server s1'));
    });

    test('clears once read, here and on the server', () async {
      await start();
      final message = api.post('netcode', 'hello');
      live.event('message_created', message.seq, message: message);
      await pumpEventQueue();
      expect(channel('netcode').unread, 1);
      session.markRead(session.timeline!);
      expect(channel('netcode').unread, 0);
      expect(api.log, contains('read netcode ${message.seq}'));
      final requests = api.log.length;
      session.markRead(session.timeline!);
      expect(api.log, hasLength(requests), reason: 'nothing new to mark');
    });

    test('loads the counts again when another device reads', () async {
      await start();
      api.log.clear();
      live.push({'type': 'channel_read', 'channel_id': 'releases', 'seq': 99});
      await pumpEventQueue();
      expect(api.log, ['server s1', 'threads s1']);
    });
  });

  test('shows live messages in the open channel', () async {
    await start();
    final message = api.post('netcode', 'hello');
    live.event('message_created', message.seq, message: message);
    await pumpEventQueue();
    expect(session.timeline!.messages.single.body, 'hello');
  });

  test('shows the new name of someone who changed it', () async {
    await start();
    api.memberList = const [
      Member(id: 'ann', username: 'ann', displayName: 'Ann'),
      Member(id: 'ben', username: 'ben', displayName: 'Benny'),
    ];
    live.event('member_updated', 101);
    await pumpEventQueue();
    expect(session.nameOf('ben'), 'Benny');
  });

  test('loads the members once for many changes', () async {
    await start();
    final hold = api.holdMembers = Completer();
    api.log.clear();
    for (var seq = 101; seq <= 150; seq++) {
      live.event('member_joined', seq);
    }
    await pumpEventQueue();
    api.memberList = [
      ...api.memberList,
      const Member(id: 'eve', username: 'eve', displayName: 'Eve'),
    ];
    hold.complete();
    await pumpEventQueue();
    expect(session.nameOf('eve'), 'Eve');
    // One was under way when the rest came, so it may have missed them.
    expect(api.log.where((line) => line == 'members s1'), hasLength(2));
  });

  testWidgets('keeps trying to load members that changed', (tester) async {
    session.start();
    await tester.pump();
    live.ready({'s1': 100});
    await tester.pump();
    api.memberList = const [
      Member(id: 'ann', username: 'ann', displayName: 'Ann'),
      Member(id: benId, username: 'ben', displayName: 'Benny'),
    ];
    api.failure = ApiException.offline;
    live.event('member_updated', 101);
    await tester.pump();
    expect(session.nameOf(benId), 'Ben');
    api.failure = null;
    await tester.pump(const Duration(seconds: 10));
    expect(session.nameOf(benId), 'Benny');
  });

  test('keeps no members of a server that was left meanwhile', () async {
    await start();
    final hold = api.holdMembers = Completer();
    live
      ..event('member_joined', 101)
      ..push({'type': 'removed', 'server_id': 's1'});
    await pumpEventQueue();
    hold.complete();
    await pumpEventQueue();
    expect(session.nameOf(benId, serverId: 's1'), 'Someone');
  });

  test('resumes after the last event it saw', () async {
    await start();
    live.event('member_joined', 140);
    live.drop();
    await pumpEventQueue();
    session.tryNow();
    await pumpEventQueue();
    expect((live.socket.sent.single! as Map)['cursors'], {'s1': 140});
  });

  test('loads everything again when too much was missed', () async {
    await start();
    api.post('netcode', 'missed');
    live.push({'type': 'resync', 'server_id': 's1', 'seq': 900});
    await pumpEventQueue();
    expect(session.timeline!.messages.single.body, 'missed');
  });

  test(
    'drops what a deleted account wrote, also from an open thread',
    () async {
      final root = api.post('netcode', 'their words');
      api.post('netcode', 'an answer', by: 'ann', root: root.id);
      await start();
      session.openThread(session.timeline!.messages.single);
      await pumpEventQueue();
      api.eraseAuthor(benId);
      live.push({'type': 'resync', 'server_id': 's1', 'seq': 900});
      await pumpEventQueue();
      for (final message in [
        session.thread!.root!,
        session.timeline!.messages.single,
      ]) {
        expect(message.body, isEmpty);
        expect(message.authorId, deletedAccountId);
        expect(message.authorName, 'Deleted account');
      }
      expect(session.thread!.messages.single.body, 'an answer');
    },
  );

  testWidgets('keeps trying to load what a resync asked for', (tester) async {
    session.start();
    await tester.pump();
    live.ready({'s1': 100});
    await tester.pump();
    final missed = api.post('releases', 'missed');
    api.post('netcode', 'missed too');
    api.serverList = [
      api.serverList.single.withChannels([
        for (final channel in api.serverList.single.channels)
          channel.id == 'releases' ? channel.withRead(unread: 1) : channel,
      ]),
    ];
    api.failure = ApiException.offline;
    live.push({'type': 'resync', 'server_id': 's1', 'seq': missed.seq + 1});
    await tester.pump();
    expect(session.timeline!.messages, isEmpty);
    api.failure = null;
    await tester.pump(const Duration(seconds: 10));
    expect(session.timeline!.messages.single.body, 'missed too');
    expect(channel('releases').unread, 1);
    expect(session.nameOf(benId), 'Ben');
  });

  test('shows a server that was joined elsewhere while offline', () async {
    await start();
    live.drop();
    await pumpEventQueue();
    api.serverList = [
      ...api.serverList,
      const ServerDetails(id: 's2', name: 'Friday raids', seq: 7),
    ];
    session.tryNow();
    await pumpEventQueue();
    live.ready({'s1': 100, 's2': 7});
    await pumpEventQueue();
    expect([for (final s in session.servers) s.id], ['s1', 's2']);
  });

  test('starts once however often it is asked to', () async {
    api.failure = ApiException.offline;
    session.start();
    await pumpEventQueue();
    api
      ..failure = null
      ..log.clear();
    session
      ..tryNow()
      ..tryNow();
    await pumpEventQueue();
    expect(api.log.where((line) => line == 'me'), hasLength(1));
    expect(live.attempts, 1);
  });

  test('sends waiting messages when the connection is back', () async {
    await start();
    api.failure = ApiException.offline;
    await session.timeline!.send('Hi');
    api.failure = null;
    live.drop();
    await pumpEventQueue();
    session.tryNow();
    await pumpEventQueue();
    live.ready();
    await pumpEventQueue();
    expect(api.posted.single.body, 'Hi');
    expect(session.timeline!.pending, isEmpty);
  });

  test('follows servers being joined and left', () async {
    await start();
    await session.acceptInvite('c0de');
    expect(session.server!.name, 'Friday raids');
    expect(session.channel, isNull);
    live.push({'type': 'removed', 'server_id': 's2'});
    await pumpEventQueue();
    expect(session.server!.name, 'nullHybrid');
    expect(session.servers, hasLength(1));
  });

  test('closes a channel that was deleted or hidden', () async {
    await start();
    session.selectChannel('releases');
    final old = api.serverList.single;
    api.serverList = [
      ServerDetails(
        id: old.id,
        name: old.name,
        seq: 105,
        channels: old.channels.where((c) => c.id != 'releases').toList(),
      ),
    ];
    live.event('channels_changed', 105);
    await pumpEventQueue();
    expect(session.channel!.id, 'netcode');
  });

  test('loads a channel again when it comes back', () async {
    await start();
    final all = api.serverList;
    api.serverList = [
      all.single.withChannels([
        for (final channel in all.single.channels)
          if (channel.id != 'netcode') channel,
      ]),
    ];
    live.event('access_changed', 105);
    await pumpEventQueue();
    expect(session.channel!.id, 'releases');
    api.post('netcode', 'missed');
    api.serverList = all;
    live.event('access_changed', 110);
    await pumpEventQueue();
    session.selectChannel('netcode');
    await pumpEventQueue();
    expect(session.timeline!.messages.single.body, 'missed');
  });

  group('what notifications need', () {
    late List<ArrivedMessage> arrived;

    Future<void> listen() async {
      await start();
      arrived = [];
      session.arrivals.listen(arrived.add);
    }

    void send(Message message) =>
        live.event('message_created', message.seq, message: message);

    test('messages from others arrive once, with where they are', () async {
      await listen();
      final hello = api.post('releases', 'hi <@ann>');
      send(hello);
      send(hello);
      send(api.post('releases', 'mine', by: 'ann'));
      await pumpEventQueue();
      final one = arrived.single;
      expect((one.serverId, one.serverName), ('s1', 'nullHybrid'));
      expect(one.channel.id, 'releases');
      expect((one.isMention, one.isFollowedThread), (true, false));
    });

    test('replies say whether their thread is followed', () async {
      final mine = api.post('netcode', 'mine', by: 'ann');
      final followed = api.post('netcode', 'followed');
      final other = api.post('netcode', 'other');
      api.post('netcode', 'early', root: followed.id);
      api.followed.add(followed.id);
      await listen();
      for (final root in [mine, followed, other]) {
        send(api.post('netcode', 'reply', root: root.id));
      }
      await pumpEventQueue();
      expect(
        [for (final one in arrived) one.isFollowedThread],
        [true, true, false],
      );
    });

    test('reads, deletions and lost channels are told', () async {
      final reads = <(String, int)>[];
      final gone = <String>[];
      await start();
      session.reads.listen((mark) => reads.add((mark.id, mark.seq)));
      session.deletions.listen(gone.add);
      session.lostChannels.listen(gone.add);
      final message = api.post('netcode', 'hello');
      send(message);
      await pumpEventQueue();
      session.markRead(session.timeline!);
      live
        ..push({'type': 'channel_read', 'channel_id': 'releases', 'seq': 7})
        ..push({'type': 'thread_read', 'root_id': 'm1', 'seq': 8});
      await pumpEventQueue();
      expect(reads, [('netcode', message.seq), ('releases', 7), ('m1', 8)]);
      await api.delete(message.id);
      live.event('message_updated', 120, message: api.posted.last);
      api.serverList = [api.serverList.single.withChannels(const [])];
      live.event('access_changed', 121);
      await pumpEventQueue();
      expect(gone, [message.id, 'workshop', 'netcode', 'releases']);
      var hasEnded = false;
      unawaited(session.ended.then((_) => hasEnded = true));
      session.dispose();
      await pumpEventQueue();
      expect(hasEnded, isTrue);
      session = make();
    });
  });

  group('opening a message', () {
    test('goes to its channel', () async {
      api.pageSize = 2;
      final old = api.post('netcode', 'old');
      for (var n = 0; n < 5; n++) {
        api.post('netcode', '$n');
      }
      await start();
      session.selectChannel('releases');
      await session.openAt(old);
      expect(session.channel!.id, 'netcode');
      expect(session.timeline!.target!.id, old.id);
      expect(session.timeline!.messages.first.id, old.id);
    });

    test('goes to its thread, wherever that started', () async {
      api.pageSize = 2;
      final root = api.post('netcode', 'root');
      final reply = api.post('netcode', 'reply', root: root.id);
      for (var n = 0; n < 5; n++) {
        api.post('netcode', '$n');
      }
      await start();
      session.selectChannel('releases');
      await session.openAt(reply);
      expect(api.log, contains('message ${root.id}'));
      expect(session.channel!.id, 'netcode');
      expect(session.timeline!.target, isNull);
      expect(session.thread!.root!.body, 'root');
      expect(session.thread!.target!.id, reply.id);
    });

    test('says so when its channel is gone', () async {
      await start();
      final message = api.post('secret', 'x');
      await expectLater(session.openAt(message), throwsA(isA<ApiException>()));
      expect(session.channel!.id, 'netcode');
    });
  });

  test('makes a channel and opens it', () async {
    await start();
    await session.createChannel('Lounge', ChannelKind.voice);
    expect(api.log, contains('create Lounge voice'));
    expect(session.channel!.name, 'Lounge');
  });

  testWidgets('keeps the list of followed threads up to date', (tester) async {
    final root = api.post('netcode', 'root');
    final reply = api.post('netcode', 'reply', root: root.id);
    session.start();
    await tester.pump();
    live.ready({'s1': 100});
    await tester.pump();
    expect(session.followedThreads, isEmpty);
    api.followed.add(root.id);
    live.push({
      'type': 'thread_followed',
      'root_id': root.id,
      'following': true,
    });
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(session.followedThreads!.single.unread, 1);
    api.threadReads[root.id] = reply.seq;
    live.push({'type': 'thread_read', 'root_id': root.id, 'seq': reply.seq});
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(session.followedThreads!.single.unread, 0);
    // Missed while away.
    live.drop();
    await tester.pump();
    api.post('netcode', 'late', root: root.id);
    session.tryNow();
    await tester.pump();
    live.ready({'s1': 200});
    await tester.pump();
    expect(session.followedThreads!.single.unread, 1);
    await session.follow(root, isFollowing: false);
    expect(session.followedThreads, isEmpty);
  });

  group('threads', () {
    test('send waiting replies after being closed', () async {
      final root = api.post('netcode', 'root');
      await start();
      session.openThread(root);
      await pumpEventQueue();
      api.failure = ApiException.offline;
      await session.thread!.send('late reply');
      session.selectChannel('releases');
      live.drop();
      await pumpEventQueue();
      api.failure = null;
      session.tryNow();
      await pumpEventQueue();
      live.ready({'s1': 101});
      await pumpEventQueue();
      expect(api.posted.last.body, 'late reply');
      expect(api.posted.last.threadRootId, root.id);
    });

    test('keep what was started when they are opened again', () async {
      final root = api.post('netcode', 'root');
      final other = api.post('netcode', 'other');
      await start();
      session.openThread(root);
      session.thread!.draft = 'half a thought';
      session.openThread(other);
      expect(session.thread!.draft, '');
      api.post('netcode', 'reply', root: root.id);
      session.openThread(root);
      await pumpEventQueue();
      expect(session.thread!.draft, 'half a thought');
      expect(session.thread!.messages.single.body, 'reply');
    });

    test('are forgotten with their channel', () async {
      final root = api.post('netcode', 'root');
      await start();
      session.openThread(root);
      api.failure = ApiException.offline;
      await session.thread!.send('too late');
      api
        ..failure = null
        ..serverList = [api.serverList.single.withChannels(const [])];
      live.event('access_changed', 105);
      await pumpEventQueue();
      expect(session.thread, isNull);
      api.log.clear();
      live.ready({'s1': 105});
      await pumpEventQueue();
      expect(api.log, isNot(contains('send too late')));
    });

    test('are each marked as read', () async {
      final first = api.post('netcode', 'first');
      final second = api.post('netcode', 'second');
      final early = api.post('netcode', 'early', root: first.id);
      final late = api.post('netcode', 'late', root: second.id);
      await start();
      for (final root in [second, first, second]) {
        session.openThread(root);
        await pumpEventQueue();
        session.markRead(session.thread!);
      }
      expect(api.log.where((line) => line.startsWith('read thread')), [
        'read thread ${second.id} ${late.seq}',
        'read thread ${first.id} ${early.seq}',
      ]);
    });

    test('open beside the channel and take live replies', () async {
      await start();
      final root = api.post('netcode', 'root');
      live.event('message_created', root.seq, message: root);
      await pumpEventQueue();
      session.openThread(session.timeline!.messages.single);
      await pumpEventQueue();
      final reply = api.post('netcode', 'reply', root: root.id);
      live.event('message_created', reply.seq, message: reply);
      await pumpEventQueue();
      expect(session.thread!.messages.single.body, 'reply');
      expect(session.thread!.root!.replyCount, 1);
      expect(session.timeline!.messages.single.replyCount, 1);
      session.selectChannel('releases');
      expect(session.thread, isNull);
    });

    test('lower the count when a reply is deleted', () async {
      final root = api.post('netcode', 'root');
      final reply = api.post('netcode', 'reply', root: root.id);
      await start();
      expect(session.timeline!.messages.single.replyCount, 1);
      await api.delete(reply.id);
      final deleted = api.posted.last;
      api.posted[0] = root;
      live.event('message_updated', 110, message: deleted);
      await pumpEventQueue();
      expect(session.timeline!.messages.single.replyCount, 0);
    });
  });

  group('temporary channels', () {
    const match = Channel(
      id: 'match',
      name: 'Match 2',
      kind: ChannelKind.voice,
      temporary: Temporary(madeBy: benId, maxPeople: 2),
      permissions: FakeNull9Api.everything,
    );
    const full = ApiException(ApiProblem.conflict, 'That channel is full.');
    const takenOut = CallState(
      notice: 'You were removed from the call.',
      wasTakenOut: true,
    );
    int asked() => api.log.where((line) => line == 'call match').length;

    setUp(() {
      final server = api.serverList.first;
      api.serverList = [
        server.withChannels([...server.channels, match]),
        ...api.serverList.skip(1),
      ];
    });

    /// Everything that waits has to start on the same clock.
    void onFakeClock(void Function(void Function([int seconds]) wait) body) =>
        fakeAsync((time) {
          session.dispose();
          live = FakeLive();
          calls = FakeCallService();
          session = make();
          void wait([int seconds = 0]) =>
              time.elapse(Duration(seconds: seconds, milliseconds: 1));
          session.start();
          wait();
          live.ready({'s1': 100});
          wait();
          body(wait);
        });

    void join(void Function([int seconds]) wait) {
      session.joinCall(channel('match'));
      wait();
      expect(session.callChannel!.id, 'match');
    }

    test('are made without leaving what is on screen', () async {
      await start();
      final made = await session.makeTemporaryChannel(
        'Match 3',
        groupId: 'games',
        maxPeople: 5,
      );
      expect(api.log, contains('make temporary Match 3 in games for 5'));
      expect(made!.name, 'Match 3');
      expect(session.channel!.id, 'netcode');
    });

    test('say by name that they are full, with nothing to try', () async {
      await start();
      await session.joinCall(channel('workshop'));
      api.callFailure = full;
      await session.joinCall(channel('match'));
      expect(session.callNotice, 'Match 2 is full.');
      expect(session.callToRetry, isNull);
      expect(session.failedCall, isNull);
      expect(session.callChannel!.id, 'workshop');
    });

    test('are asked for once more when someone else got the last place', () {
      onFakeClock((wait) {
        join(wait);
        calls.setMuted(true);
        calls.state.value = takenOut;
        wait();
        expect(session.callNotice, contains('Asking once more'));
        expect(session.callToRetry, isNull);
        wait(2);
        expect(asked(), 2);
        expect(session.callChannel!.id, 'match');
        expect(calls.state.value.isMuted, isTrue);
        expect(session.callNotice, isNull);
        // Never a third time.
        calls.state.value = takenOut;
        wait(5);
        expect(asked(), 2);
        expect(session.callNotice, takenOut.notice);
      });
    });

    test('say that they are full after asking once more', () {
      onFakeClock((wait) {
        join(wait);
        api.callFailure = full;
        calls.state.value = takenOut;
        wait(2);
        expect(session.callNotice, 'Match 2 is full.');
        expect(session.callToRetry, isNull);
        // How that call ended says nothing about this one.
        session.joinCall(channel('match'));
        wait(2);
        expect(asked(), 3);
      });
    });

    test('are not joined again after joining another call', () {
      onFakeClock((wait) {
        join(wait);
        calls.state.value = takenOut;
        wait();
        session.joinCall(channel('workshop'));
        wait(2);
        expect(asked(), 1);
        expect(session.callChannel!.id, 'workshop');
      });
    });

    test('are not joined again after signing out', () {
      onFakeClock((wait) {
        join(wait);
        calls.state.value = takenOut;
        wait();
        final leaves = calls.leaveCount;
        session.dispose();
        wait(2);
        expect(asked(), 1);
        expect(calls.leaveCount, leaves);
      });
    });

    test('are asked for once more when that happened while joining', () {
      onFakeClock((wait) {
        final hold = calls.holdJoin = Completer();
        session.joinCall(channel('match'));
        wait();
        calls
          ..state.value = takenOut
          ..holdJoin = null;
        hold.completeError(CallException(takenOut.notice!));
        wait(2);
        expect(asked(), 2);
        expect(session.callChannel!.id, 'match');
      });
    });

    test('stay closed to someone whom a moderator took out', () {
      onFakeClock((wait) {
        join(wait);
        calls.state.value = takenOut;
        wait();
        final server = api.serverList.first;
        api.serverList = [
          server.withChannels([
            for (final channel in server.channels)
              if (channel.id != 'match')
                channel
              else
                const Channel(
                  id: 'match',
                  name: 'Match 2',
                  kind: ChannelKind.voice,
                  isTakenOut: true,
                  temporary: Temporary(maxPeople: 2),
                ),
          ]),
        ];
        live.push({'type': 'call_removed', 'channel_id': 'match', 'by': benId});
        wait(2);
        expect(asked(), 1);
        expect(session.callNotice, contains('Ben took you out'));
      });
    });
  });

  group('calls', () {
    test('join with an access token from the server', () async {
      await start();
      await session.joinCall(channel('workshop'));
      expect(api.log, contains('call workshop'));
      expect(session.callChannel!.id, 'workshop');
      expect(calls.state.value.phase, CallPhase.inCall);
      await session.leaveCall();
      expect(session.callChannel, isNull);
    });

    test('say why others will see this device as a new one', () async {
      for (final (isLocked, text) in [
        (true, "can't be used"),
        (false, 'gone'),
      ]) {
        session.dispose();
        session = make(
          deviceKey: FakeSecretStore()
            ..wasSaved = true
            ..isBroken = isLocked,
        );
        await start();
        await session.joinCall(channel('workshop'));
        expect(session.callNotice, isNull);
        // The library that makes the key is not loaded here.
        await calls.joined!.keys!.devices
            .forCall(calls.joined!.identity)
            .then<void>((_) {}, onError: (_) {});
        expect(session.callNotice, contains(text));
        await session.leaveCall();
      }
    });

    test('say when the list of verified people can not be used', () async {
      for (final (isLocked, text) in [
        (true, "can't be read"),
        (false, 'gone'),
      ]) {
        session.dispose();
        session = make(
          list: FakeSecretStore()
            ..wasSaved = true
            ..isBroken = isLocked,
        );
        await start();
        expect(session.callNotice, contains(text));
      }
    });

    test('tell the key channel which devices are verified', () async {
      api.memberList = [
        ...api.memberList,
        const Member(id: 'eve', username: 'eve', displayName: 'Ben'),
      ];
      await start();
      await session.joinCall(channel('workshop'));
      final keys = calls.joined!.keys!;
      expect(keys.trustOf(benId, 'b'), DeviceTrust.notVerified);
      expect(keys.trustOf('eve', 'e'), DeviceTrust.notVerified);
      await session.knownDevices.verify(
        userId: benId,
        deviceKey: 'b',
        name: 'Someone I met',
        username: 'ben.old',
      );
      expect(keys.trustOf(benId, 'b'), DeviceTrust.verified);
      // The server gives both of them the same name now.
      expect(keys.trustOf('eve', 'e'), DeviceTrust.sameName);
    });

    test('agree on keys over the live connection', () async {
      await start();
      await session.joinCall(channel('workshop'));
      final access = calls.joined!;
      expect(access.testKey, isNull);
      final keys = access.keys!;
      expect(keys.channelId, 'workshop');
      expect(keys.nameOf(benId), 'Ben');
      final got = <Object?>[];
      keys.messages.listen((message) => got.add(message['type']));
      keys.reconnections.listen((_) => got.add('connected'));
      live.push({'type': 'call_wait', 'channel_id': 'workshop'});
      await pumpEventQueue();
      keys.send({'type': 'call_leave'});
      expect(live.socket.sent.last, {'type': 'call_leave'});
      live.ready();
      await pumpEventQueue();
      expect(got, ['call_wait', 'connected']);
    });

    test('hear at once that the live connection is gone', () async {
      await start();
      await session.joinCall(channel('workshop'));
      final keys = calls.joined!.keys!;
      final got = <String>[];
      keys.disconnections.listen((_) => got.add('gone ${keys.isConnected}'));
      keys.reconnections.listen((_) => got.add('back ${keys.isConnected}'));
      expect(keys.isConnected, isTrue);
      session.pause();
      expect(got, ['gone false']);
      session.resume();
      await pumpEventQueue();
      live.ready();
      await pumpEventQueue();
      expect(got.last, 'back true');
      got.clear();
      live.drop();
      await pumpEventQueue();
      expect(got, ['gone false']);
    });

    test('ask for access to whisper, and refuse to listen for now', () async {
      await start();
      await session.joinCall(channel('workshop'));
      final keys = calls.joined!.keys!;
      final access = await keys.whisperAccess('attic');
      expect(api.log, contains('whisper attic'));
      expect(access.server, api.grant.url);
      // Until the app shows who whispers.
      expect(keys.acceptsWhispersFrom(benId), isFalse);
    });

    test('keep the names of their server while another is open', () async {
      await start();
      await session.joinCall(channel('workshop'));
      session.selectServer('s2');
      expect(calls.joined!.keys!.nameOf(benId), 'Ben');
    });

    test('put a share on the streams page', () async {
      await start();
      await session.joinCall(channel('workshop'));
      final stream = (await calls.joined!.beginStream!())!;
      expect(api.log, contains('stream  in workshop, not the planned one'));
      expect(session.streams.find(stream.id)!.channelId, 'workshop');
      stream.end();
      await pumpEventQueue();
      expect(api.log, contains('end ${stream.id}'));
    });

    test('get a place for a share from the server', () async {
      await start();
      await session.joinCall(channel('workshop'));
      final askToShare = calls.joined!.askToShare!;
      Future<SharePlace?> ask() => askToShare(withSound: false);
      expect(await ask(), (
        server: 'wss://share.example',
        token: 'share token',
      ));
      expect(api.log, contains('share workshop'));
      await askToShare(withSound: true);
      expect(api.log, contains('share workshop with sound'));

      for (final problem in ApiProblem.values) {
        api.failure = ApiException(problem, 'Why.');
        final isFinal = const {
          ApiProblem.forbidden,
          ApiProblem.notFound,
          ApiProblem.signedOut,
        }.contains(problem);
        if (isFinal) {
          await expectLater(ask(), throwsA(isA<CallException>()));
        } else {
          expect(await ask(), isNull, reason: '$problem');
        }
      }
      api.failure = null;
    });

    test('say why a share ended by itself, once', () async {
      await start();
      await session.joinCall(channel('workshop'));
      void change(String? why, {bool isMuted = false}) =>
          calls.state.value = CallState(
            phase: CallPhase.inCall,
            isMuted: isMuted,
            shareNotice: why,
          );
      change('Your share ended.');
      expect(session.callNotice, 'Your share ended.');
      session.dismissCallNotice();
      change('Your share ended.', isMuted: true);
      expect(session.callNotice, isNull);
      change(null);
      change('Your share ended.');
      expect(session.callNotice, 'Your share ended.');
    });

    test('are refused with a token for someone else', () async {
      await start();
      api.grant = CallGrant(
        url: 'wss://calls.example',
        token: FakeNull9Api.callToken('$benId:1'),
      );
      await session.joinCall(channel('workshop'));
      expect(calls.joined, isNull);
      expect(session.callChannel, isNull);
      expect(session.callNotice, contains('broken call token'));
    });

    test('leave the old channel before joining a new one', () async {
      await start();
      await session.joinCall(channel('workshop'));
      await session.joinCall(channel('workshop'));
      expect(calls.leaveCount, 1);
    });

    group('that someone moves to', () {
      setUp(() async {
        api.addLounge();
        await start();
        await session.joinCall(channel('workshop'));
      });

      test('are joined as muted as they were', () async {
        await calls.setMuted(true);
        await session.joinCall(channel('lounge'));
        expect(session.callChannel!.id, 'lounge');
        expect(calls.state.value.isMuted, isTrue);
        await calls.setMuted(false);
        await session.joinCall(channel('workshop'));
        expect(calls.state.value.isMuted, isFalse);
      });

      test('keep night voice, which ends when they leave', () async {
        calls.nightVoice.turnOn();
        await session.joinCall(channel('lounge'));
        expect(calls.nightVoice.isOn, isTrue);
        await session.leaveCall();
        expect(calls.nightVoice.isOn, isFalse);
        await session.joinCall(channel('lounge'));
        expect(calls.nightVoice.isOn, isFalse);
      });

      test('lose night voice if the next call does not work', () async {
        calls.nightVoice.turnOn();
        calls.joinError = const CallException('No.');
        await session.joinCall(channel('lounge'));
        expect(session.callChannel, isNull);
        expect(calls.nightVoice.isOn, isFalse);
      });

      test('are joined as deafened as they were', () async {
        await calls.setDeafened(true);
        await session.joinCall(channel('lounge'));
        expect(calls.state.value.isDeafened, isTrue);
        expect(calls.state.value.isMuted, isTrue);
        await session.leaveCall();
        await session.joinCall(channel('lounge'));
        expect(calls.state.value.isDeafened, isFalse);
        expect(calls.state.value.isMuted, isFalse);
      });

      test('stay muted after a phone call, but hear again', () async {
        for (final wasDeafened in [false, true]) {
          calls.showPhone(
            PhoneBreak(isBusy: true, wasDeafened: wasDeafened),
            isMuted: true,
            isDeafened: true,
          );
          await session.joinCall(channel(wasDeafened ? 'workshop' : 'lounge'));
          expect(calls.state.value.isMuted, isTrue);
          expect(calls.state.value.isDeafened, wasDeafened);
        }
      });

      test('keep a mute from while the server was asked', () async {
        final hold = api.holdCall = Completer();
        final moving = session.joinCall(channel('lounge'));
        await pumpEventQueue();
        expect(session.isJoining(channel('lounge')), isTrue);
        expect(session.canJoin(channel('lounge')), isFalse);
        expect(session.callChannel!.id, 'workshop');
        await calls.setMuted(true);
        hold.complete();
        await moving;
        expect(calls.state.value.isMuted, isTrue);
      });

      test('keep a mute when they change their mind on the way', () async {
        await calls.setMuted(true);
        final hold = calls.holdJoin = Completer();
        final first = session.joinCall(channel('lounge'));
        await pumpEventQueue();
        expect(calls.state.value.phase, CallPhase.joining);
        calls.holdJoin = null;
        await session.joinCall(channel('workshop'));
        hold.complete();
        await first;
        expect(session.callChannel!.id, 'workshop');
        expect(calls.state.value.phase, CallPhase.inCall);
        expect(calls.state.value.isMuted, isTrue);
      });

      test('leave them in the old one when the server refuses', () async {
        api.failure = const ApiException(ApiProblem.refused, 'Lounge is full.');
        await session.joinCall(channel('lounge'));
        expect(session.callNotice, 'Lounge is full.');
        expect(session.callChannel!.id, 'workshop');
        expect(calls.state.value.phase, CallPhase.inCall);
        expect(session.channelBefore, isNull);
        expect(session.isJoining(channel('lounge')), isFalse);
      });

      test('let them go back when joining fails', () async {
        await calls.setMuted(true);
        calls.joinError = const CallException('No connection.');
        await session.joinCall(channel('lounge'));
        expect(session.callNotice, 'No connection.');
        expect(session.callChannel, isNull);
        expect(session.channelBefore!.id, 'workshop');
        // Trying again keeps the way back.
        await session.retryCall();
        expect(session.channelBefore!.id, 'workshop');
        calls.joinError = null;
        await session.goBack();
        expect(session.callChannel!.id, 'workshop');
        expect(session.channel!.id, 'workshop');
        expect(calls.state.value.isMuted, isTrue);
        expect(session.callNotice, isNull);
        expect(session.channelBefore, isNull);
      });

      test('forget the mute once the person has given up', () async {
        await calls.setMuted(true);
        calls.joinError = const CallException('No connection.');
        await session.joinCall(channel('lounge'));
        calls.joinError = null;
        session.dismissCallNotice();
        expect(session.channelBefore, isNull);
        await session.joinCall(channel('lounge'));
        expect(calls.state.value.isMuted, isFalse);
      });

      test('say nothing of one that was given up for another', () async {
        final hold = api.holdCall = Completer();
        final first = session.joinCall(channel('lounge'));
        await pumpEventQueue();
        api.holdCall = null;
        await session.joinCall(channel('workshop'));
        hold.completeError(
          const ApiException(ApiProblem.refused, 'Lounge is full.'),
        );
        await first;
        expect(session.callNotice, isNull);
        expect(session.callChannel!.id, 'workshop');
      });
    });

    test('are joined again as muted as before they broke down', () async {
      await start();
      await session.joinCall(channel('workshop'));
      await calls.setMuted(true);
      calls.state.value = const CallState(
        notice: 'Encryption stopped working.',
        trouble: CallTrouble.encryption,
      );
      calls.joinError = const CallException('No connection.');
      await session.retryCall();
      expect(session.callNotice, 'No connection.');
      calls.joinError = null;
      await session.retryCall();
      expect(calls.state.value.phase, CallPhase.inCall);
      expect(calls.state.value.isMuted, isTrue);
      await session.leaveCall();
      await session.joinCall(channel('workshop'));
      expect(calls.state.value.isMuted, isFalse);
    });

    test('are over when the call service says so', () async {
      await start();
      await session.joinCall(channel('workshop'));
      calls.state.value = const CallState(notice: 'The call ended.');
      expect(session.callChannel, isNull);
      expect(session.callNotice, 'The call ended.');
      session.dismissCallNotice();
      expect(session.callNotice, isNull);
    });

    test('start with the microphone closed', () async {
      await start();
      await session.joinCall(channel('workshop'));
      expect(calls.state.value.phase, CallPhase.inCall);
      expect(calls.state.value.isMicrophoneOpen, isFalse);
    });

    test('go on without a microphone, and say when it works', () async {
      await start();
      calls.microphoneProblem = MicrophoneProblem.refused;
      await session.joinCall(channel('workshop'));
      expect(calls.state.value.phase, CallPhase.inCall);
      expect(session.callNotice, isNull);
      calls.findMicrophone(MicrophoneProblem.blocked);
      expect(session.callNotice, isNull);

      calls.findMicrophone(null);
      expect(calls.state.value.isMuted, isTrue);
      expect(session.callNotice, contains('Unmute when you are ready'));
    });

    test('say nothing of the microphone once they are over', () async {
      await start();
      calls.microphoneProblem = MicrophoneProblem.refused;
      await session.joinCall(channel('workshop'));
      await session.leaveCall();
      expect(session.callNotice, isNull);
    });

    test('say why they could not be joined', () async {
      await start();
      calls.joinError = const CallException('No microphone.');
      await session.joinCall(channel('workshop'));
      expect(session.callNotice, 'No microphone.');
      expect(session.callChannel, isNull);
      calls.joinError = null;
      api.failure = ApiException.offline;
      await session.joinCall(channel('workshop'));
      expect(session.callNotice, ApiException.offline.message);
      api.failure = null;
      await session.joinCall(channel('workshop'));
      expect(session.callNotice, isNull);
    });

    test('can be tried again after something went wrong', () async {
      await start();
      expect(session.callToRetry, isNull);
      calls.joinError = const CallException(
        'No keys.',
        trouble: CallTrouble.encryption,
      );
      await session.joinCall(channel('workshop'));
      expect(session.failedCall?.wasIn, isFalse);
      expect(session.failedCall?.trouble, CallTrouble.encryption);
      expect(session.callToRetry?.id, 'workshop');
      calls.joinError = null;
      await session.retryCall();
      expect(session.callChannel?.id, 'workshop');
      expect(session.callNotice, isNull);
      expect(session.callToRetry, isNull);
      calls.state.value = const CallState(
        notice: 'The server broke a rule.',
        trouble: CallTrouble.brokenRule,
      );
      expect(session.callToRetry?.id, 'workshop');
      expect(session.failedCall?.wasIn, isTrue);
      expect(session.failedCall?.trouble, CallTrouble.brokenRule);
      session.dismissCallNotice();
      expect(session.callToRetry, isNull);
    });

    group('in another network', () {
      late FakeNetworks networks;

      Future<void> startAt(String address) async {
        networks = FakeNetworks();
        session.dispose();
        session = make(networks: networks, address: address);
        await start();
        expect(networks.isUrgent, isFalse);
        await session.joinCall(channel('workshop'));
        expect(networks.isUrgent, isTrue);
      }

      Future<void> lose() async {
        calls.state.value = const CallState(
          notice: 'The connection was lost.',
          wasLost: true,
        );
        await pumpEventQueue();
      }

      test('go over at once, and the messages after them', () async {
        await startAt('192.168.1.2');
        final before = live.attempts;
        var wasConnected = false;
        calls.onMove = () =>
            wasConnected = session.liveStatus.value.isConnected;
        networks.controller.add(NetworkKind.mobile);
        expect(calls.moves, [NetworkKind.mobile]);
        expect(wasConnected, isTrue);
        expect(session.liveStatus.value.isConnected, isFalse);
        await pumpEventQueue();
        expect(live.attempts, before + 1);
        expect(session.callChannel?.id, 'workshop');
      });

      test('say that the server only works at home', () async {
        await startAt('192.168.1.2');
        networks.controller.add(NetworkKind.mobile);
        await lose();
        expect(session.homeCall, HomeCall.away);
        expect(session.callToRetry, isNull);
        expect(networks.isUrgent, isTrue);
        session.dismissCallNotice();
        expect(session.homeCall, isNull);
        expect(networks.isUrgent, isFalse);
        await session.joinCall(channel('workshop'));
        networks.controller.add(NetworkKind.mobile);
        await lose();
        networks.controller.add(NetworkKind.mobile);
        expect(session.homeCall, HomeCall.away);
        networks.controller.add(NetworkKind.wifi);
        expect(session.homeCall, HomeCall.back);
        expect(networks.isUrgent, isFalse);
        expect(session.callToRetry?.id, 'workshop');
        await session.retryCall();
        expect(session.homeCall, isNull);
        // The same at home is an ordinary cut.
        await lose();
        expect(session.homeCall, isNull);
        expect(session.callToRetry?.id, 'workshop');
      });

      test(
        'leave the call of a guest to the connection of the guest',
        () async {
          networks = FakeNetworks();
          session.dispose();
          session = make(networks: networks, isCallElsewhere: () => true);
          await start();
          final before = live.attempts;
          networks.controller.add(NetworkKind.mobile);
          await pumpEventQueue();
          expect(calls.moves, isEmpty);
          expect(live.attempts, before + 1);
        },
      );

      test('say nothing of home for any other server', () async {
        await startAt('192.0.2.2');
        networks.controller.add(NetworkKind.mobile);
        await lose();
        expect(session.homeCall, isNull);
        expect(session.callNotice, 'The connection was lost.');
      });
    });

    test('stay muted when they are joined again', () async {
      await start();
      await session.joinCall(channel('workshop'));
      calls.state.value = const CallState(
        phase: CallPhase.inCall,
        isMuted: true,
      );
      await session.rejoinCall();
      expect(calls.leaveCount, 1);
      expect(calls.state.value.phase, CallPhase.inCall);
      expect(calls.state.value.isMuted, isTrue);
    });

    test('that you lost access to are no error to try again', () async {
      await start();
      await session.joinCall(channel('workshop'));
      live.push({'type': 'removed', 'server_id': 's1'});
      await pumpEventQueue();
      expect(session.callNotice, contains('its channel is gone'));
      expect(session.failedCall, isNull);
    });

    test('are left when you lose access to the channel', () async {
      await start();
      await session.joinCall(channel('workshop'));
      live.push({'type': 'removed', 'server_id': 's1'});
      await pumpEventQueue();
      expect(calls.leaveCount, 1);
      expect(session.callNotice, contains('You left the call'));
    });

    /// Starts to join, holds it at each wait in turn, and does [meanwhile].
    Future<void> interrupt(Future<void> Function() meanwhile) async {
      for (final reason in [
        'waiting for the server',
        'ending the microphone test',
        'connecting',
      ]) {
        final hold = Completer<void>();
        final isConnecting = reason == 'connecting';
        api.holdCall = reason == 'waiting for the server' ? hold : null;
        microphoneTest.holdStop = reason == 'ending the microphone test'
            ? hold
            : null;
        calls.holdJoin = isConnecting ? hold : null;
        await start();
        final joining = session.joinCall(channel('workshop'));
        await pumpEventQueue();
        await meanwhile();
        hold.complete();
        await joining;
        expect(calls.state.value.phase, CallPhase.idle, reason: reason);
        if (!isConnecting) expect(calls.joined, isNull, reason: reason);
        session.dispose();
        session = make();
      }
    }

    test('take over new limits for sharing at once', () async {
      api.grant = CallGrant(
        url: 'wss://calls.example',
        token: FakeNull9Api.callToken('${FakeNull9Api.ann.id}:1'),
        screenLimits: const ScreenLimits(maxHeight: 1080, maxKbps: 6000),
      );
      await start();
      await session.joinCall(channel('workshop'));
      expect(calls.shareLimits.maxHeight, 1080);
      expect(calls.shareLimits.maxKbps, 6000);
      final old = api.serverList.first;
      api.serverList = [
        ServerDetails(
          id: old.id,
          name: old.name,
          seq: old.seq,
          channels: old.channels,
          screenLimits: const ScreenLimits(maxFps: 20),
        ),
      ];
      live.event('server_updated', 101);
      await pumpEventQueue();
      expect(calls.shareLimits.maxFrameRate, 20);
      expect(calls.shareLimits.maxHeight, isNull);
    });

    test('uses the sound of the channel, and changes it at once', () async {
      void set(VoiceSound sound) {
        final old = api.serverList.first;
        api.serverList = [
          old.withChannels([
            for (final channel in old.channels)
              channel.id == 'workshop'
                  ? Channel(
                      id: channel.id,
                      name: channel.name,
                      kind: channel.kind,
                      permissions: channel.permissions,
                      sound: sound,
                    )
                  : channel,
          ]),
        ];
      }

      const music = VoiceSound(mode: SoundMode.music, kbps: 192);
      set(music);
      await start();
      expect(calls.sound, const VoiceSound());
      await session.joinCall(channel('workshop'));
      expect(calls.sound, music);
      set(const VoiceSound(kbps: 32));
      live.event('channels_changed', 101);
      await pumpEventQueue();
      expect(calls.sound, const VoiceSound(kbps: 32));
      expect(session.callNotice, contains('for voice now'));
      session.dismissCallNotice();
      set(const VoiceSound(kbps: 64));
      live.event('channels_changed', 102);
      await pumpEventQueue();
      expect(session.callNotice, isNull);
      set(music);
      live.event('channels_changed', 103);
      await pumpEventQueue();
      expect(session.callNotice, contains('others also hear the room'));
    });

    /// Joins while an older call, still closing, sets the state to idle.
    Future<void> joinBesideOldCall() async {
      await start();
      final hold = calls.holdJoin = Completer();
      final joining = session.joinCall(channel('workshop'));
      await pumpEventQueue();
      calls.state.value = const CallState();
      await pumpEventQueue();
      calls.holdJoin = null;
      hold.complete();
      await joining;
    }

    test('stay on screen when an older one closes meanwhile', () async {
      await joinBesideOldCall();
      expect(calls.state.value.phase, CallPhase.inCall);
      expect(session.callChannel?.id, 'workshop');
      session.dispose();
      await pumpEventQueue();
      expect(calls.state.value.phase, CallPhase.idle);
    });

    test('are never left running unseen when another is asked for', () async {
      await start();
      final hold = calls.holdJoin = Completer();
      final first = session.joinCall(channel('workshop'));
      await pumpEventQueue();
      final wait = api.holdCall = Completer();
      final second = session.joinCall(channel('workshop'));
      calls.state.value = const CallState();
      hold.complete();
      await first;
      expect(calls.state.value.phase, CallPhase.inCall);
      expect(session.callChannel?.id, 'workshop');
      calls.holdJoin = null;
      wait.complete();
      await second;
      expect(calls.leaveCount, 1);
      expect(calls.state.value.phase, CallPhase.inCall);
      expect(session.callChannel?.id, 'workshop');
    });

    test('end with the session even if it lost track of them', () async {
      await start();
      calls.state.value = const CallState(phase: CallPhase.inCall);
      session.dispose();
      await pumpEventQueue();
      expect(calls.state.value.phase, CallPhase.idle);
    });

    test('are over when joining comes back without one', () async {
      await start();
      final hold = calls.holdJoin = Completer();
      final joining = session.joinCall(channel('workshop'));
      await pumpEventQueue();
      await calls.leave();
      hold.complete();
      await joining;
      expect(session.callChannel, isNull);
    });

    test('stay when an earlier one that was left ends late', () async {
      await start();
      final hold = calls.holdJoin = Completer();
      final left = session.joinCall(channel('workshop'));
      await pumpEventQueue();
      await session.leaveCall();
      calls.holdJoin = null;
      await session.joinCall(channel('workshop'));
      hold.complete();
      await left;
      expect(calls.state.value.phase, CallPhase.inCall);
      expect(session.callChannel?.id, 'workshop');
    });

    test('never start after signing out', () async {
      await interrupt(() async => session.dispose());
    });

    test('never start after leaving', () async {
      await interrupt(() async => session.leaveCall());
    });

    test('never start in a server that was left', () async {
      await interrupt(() async {
        live.push({'type': 'removed', 'server_id': 's1'});
        await pumpEventQueue();
      });
    });

    test('do not start if signed out while leaving the last one', () async {
      await start();
      await session.joinCall(channel('workshop'));
      calls.joined = null;
      final hold = calls.holdLeave = Completer();
      final joining = session.joinCall(channel('workshop'));
      await pumpEventQueue();
      session.dispose();
      hold.complete();
      await joining;
      expect(calls.joined, isNull);
      session = make();
    });

    test('are left when signing out', () async {
      await start();
      await session.joinCall(channel('workshop'));
      session.dispose();
      expect(calls.leaveCount, 1);
      session = make();
    });
  });

  test('says when it cannot load a server, then recovers', () async {
    final hold = Completer<void>();
    api.holdPages = hold;
    await start();
    expect(session.timeline!.isLoaded, isFalse);
    hold.complete();
    await pumpEventQueue();
    expect(session.timeline!.isLoaded, isTrue);
  });
}
