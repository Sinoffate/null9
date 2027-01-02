import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/health/machine_health.dart';
import 'package:null9/notifications/direct_notice.dart';
import 'package:null9/notifications/notifier.dart';
import 'package:null9/notifications/notification_settings.dart';
import 'package:null9/state/session.dart';

import 'package:null9/ai/models.dart';

import 'fake_notices.dart';

final _now = DateTime.utc(2026, 12, 26, 12);

ArrivedMessage _message({
  int seq = 10,
  String channel = 'general',
  String? thread,
  bool mention = false,
  bool followed = false,
  Duration age = Duration.zero,
  String body = 'Dinner at eight?',
  String? answer,
}) => ArrivedMessage(
  serverId: 'home',
  serverName: 'Home',
  channel: Channel(
    id: channel,
    name: channel,
    kind: ChannelKind.text,
    permissions: const {},
  ),
  message: Message(
    id: 'message-$seq',
    channelId: channel,
    threadRootId: thread,
    seq: seq,
    createdAt: _now.subtract(age),
    authorId: 'ana',
    authorName: 'Ana',
    body: body,
    nonce: '$seq',
    kind: answer == null ? MessageKind.person : MessageKind.aiAnswer,
    aiAnswer: answer == null
        ? null
        : AiAnswer(text: answer, questionId: 'question'),
  ),
  isMention: mention,
  isFollowedThread: followed,
);

ArrivedMessage _stream({int seq = 10}) => ArrivedMessage(
  serverId: 'home',
  serverName: 'Home',
  channel: const Channel(
    id: 'general',
    name: 'general',
    kind: ChannelKind.voice,
  ),
  message: Message(
    id: 'message-$seq',
    channelId: 'general',
    seq: seq,
    createdAt: _now,
    authorId: 'ana',
    authorName: 'Ana',
    body: 'The last boss',
    nonce: '$seq',
    isStream: true,
  ),
  isMention: false,
  isFollowedThread: false,
);

void main() {
  late FakeNotices system;
  late ValueNotifier<NotificationSettings> settings;
  late List<ArrivedMessage> opened;
  String? onScreen;
  late Notifier notifier;
  late bool isHeldBack;
  late bool holdsStreams;
  late bool namesNobody;

  setUp(() async {
    system = FakeNotices();
    settings = ValueNotifier(const NotificationSettings());
    opened = [];
    onScreen = null;
    isHeldBack = false;
    holdsStreams = false;
    namesNobody = false;
    notifier = Notifier(
      system: system,
      settings: settings,
      isOnScreen: (arrival) =>
          (arrival.message.threadRootId ?? arrival.channel.id) == onScreen,
      textOf: (arrival) => arrival.message.body,
      open: opened.add,
      now: () => _now,
      isHeldBack: () => isHeldBack,
      isLiveHeldBack: () => holdsStreams,
      namesNobody: () => namesNobody,
    );
    await notifier.start();
  });

  test('no kind of notification takes the place of another', () async {
    await notifier.tookOutOfCall();
    await notifier.askedToWatch();
    await notifier.askStillThere(isHeard: true);
    await notifier.poked('Ana', '');
    await notifier.leavingToSleep(isWholeMinute: true);
    await notifier.yourTurn();
    for (final about in HealthPart.values) {
      await notifier.warned(
        HealthWarning(about: about, id: about.name, level: HealthState.act),
      );
    }
    expect(system.visible, hasLength(6 + HealthPart.values.length));
  });

  Future<bool> shows(ArrivedMessage arrival) async {
    system.visible.clear();
    await notifier.arrived(arrival);
    return system.visible.isNotEmpty;
  }

  group('while others can see the screen', () {
    test('messages do not show, and do not come back later', () async {
      isHeldBack = true;
      final missed = _message(mention: true);
      expect(await shows(missed), isFalse);
      await notifier.replace([missed], const {});
      expect(system.visible, isEmpty);
      isHeldBack = false;
      await notifier.replace([missed], const {});
      expect(system.visible, isEmpty);
      expect(await shows(_message(seq: 11, mention: true)), isTrue);
    });

    test('those on screen go, and what names nobody stays', () async {
      await notifier.tookOutOfCall();
      await notifier.arrived(_message(mention: true));
      expect(system.visible, hasLength(2));
      isHeldBack = true;
      await notifier.hold();
      expect(
        system.visible.values.single.title,
        'Null9 took you out of the call',
      );
      await notifier.askedToWatch();
      expect(system.visible, hasLength(2));
    });
  });

  group('someone who went live', () {
    test('goes once the channel is read up to there', () async {
      await notifier.arrived(_stream(seq: 10));
      await notifier.arrived(_stream(seq: 12));
      expect(system.visible, hasLength(2));
      await notifier.read('general', 10);
      expect(system.visible, hasLength(1));
      await notifier.read('general', 12);
      expect(system.visible, isEmpty);
    });

    test('has no title of the stream if text is hidden', () async {
      settings.value = settings.value.copyWith(hideText: true);
      await notifier.arrived(_stream());
      expect(system.visible.values.single.body, 'In general');
    });

    test('is told unless the channel is muted or set to nothing', () async {
      expect(await shows(_stream(seq: 10)), isTrue);
      settings.value = settings.value.withChannel(
        'general',
        NotifyLevel.nothing,
      );
      expect(await shows(_stream(seq: 11)), isFalse);
    });

    test('has no name while others can see the screen', () async {
      await notifier.arrived(_stream(seq: 10));
      namesNobody = true;
      await notifier.hold();
      expect(system.visible, isEmpty);
      isHeldBack = true;
      await notifier.replace([
        _stream(seq: 11),
        _message(seq: 9, mention: true),
      ], const {});
      final notice = system.visible.values.single;
      expect(notice.title, 'Someone you follow is live');
      expect(notice.body, 'Open Null9 to see who.');
      const private = DirectNotice(
        chatId: 'chat',
        number: 1,
        author: 'Ana',
        isGroup: false,
        isRequest: false,
      );
      await notifier.directArrived(private, _now);
      await notifier.replace([_stream(seq: 11)], const {}, direct: [private]);
      expect(system.visible.values.single.title, 'Someone you follow is live');
      isHeldBack = false;
      await notifier.replace([_stream(seq: 11)], const {}, direct: [private]);
      expect(system.visible, hasLength(1), reason: 'it does not come later');
      holdsStreams = true;
      await notifier.replace([_stream(seq: 12)], const {});
      expect(system.visible, isEmpty);
    });
  });

  test(
    'an answer of the AI has a title of its own, and hides as others do',
    () async {
      await notifier.arrived(
        _message(thread: 't', followed: true, answer: '**Yes**, at eight.'),
      );
      final notice = system.visible.values.single;
      expect(notice.title, startsWith('The AI answered'));
      expect(notice.body, '**Yes**, at eight.');
      settings.value = settings.value.copyWith(hideText: true);
      await notifier.arrived(
        _message(seq: 11, thread: 't', followed: true, answer: 'No.'),
      );
      expect(system.visible.values.last.body, 'Sent a message');
    },
  );

  group('which messages', () {
    test('mentions and followed threads only, unless asked', () async {
      expect(await shows(_message()), isFalse);
      expect(await shows(_message(mention: true)), isTrue);
      expect(await shows(_message(thread: 't', followed: true)), isTrue);
      expect(await shows(_message(thread: 't')), isFalse);
    });

    test('all messages', () async {
      settings.value = settings.value.withServer('home', NotifyLevel.all);
      expect(await shows(_message()), isTrue);
      expect(await shows(_message(thread: 't')), isFalse);
      expect(await shows(_message(thread: 't', mention: true)), isTrue);
    });

    test('nothing means no mentions either', () async {
      settings.value = settings.value.withServer('home', NotifyLevel.nothing);
      expect(await shows(_message(mention: true)), isFalse);
      expect(await shows(_message(thread: 't', followed: true)), isFalse);
    });

    test('a channel can differ from its server, and follow it again', () async {
      settings.value = settings.value
          .withServer('home', NotifyLevel.nothing)
          .withChannel('general', NotifyLevel.all);
      expect(await shows(_message()), isTrue);
      expect(await shows(_message(channel: 'other')), isFalse);
      settings.value = settings.value.withChannel('general', null);
      expect(await shows(_message()), isFalse);
    });

    test('a mute counts more than any level', () async {
      final levels = settings.value.withChannel('general', NotifyLevel.all);
      for (final muted in [
        levels.withChannelMuted('general', true),
        levels.withServerMuted('home', true),
      ]) {
        settings.value = muted;
        expect(await shows(_message(mention: true)), isFalse);
        expect(await shows(_message(thread: 't', followed: true)), isFalse);
      }
      settings.value = levels.withChannelMuted('other', true);
      expect(await shows(_message()), isTrue);
    });

    test('do not disturb silences everything', () async {
      settings.value = settings.value
          .withChannel('general', NotifyLevel.all)
          .copyWith(doNotDisturb: true);
      expect(await shows(_message(mention: true)), isFalse);
    });

    test('not what is on screen', () async {
      onScreen = 'general';
      expect(await shows(_message(mention: true)), isFalse);
      expect(await shows(_message(thread: 't', mention: true)), isTrue);
    });

    test('not old messages after a lost connection', () async {
      const old = Duration(minutes: 3);
      expect(await shows(_message(mention: true, age: old)), isFalse);
    });

    test('not what another device has already read', () async {
      await notifier.read('general', 10);
      expect(await shows(_message(seq: 10, mention: true)), isFalse);
      expect(await shows(_message(seq: 11, mention: true)), isTrue);
    });
  });

  group('what they say', () {
    test('who, where and what', () async {
      await notifier.arrived(_message(mention: true));
      expect(system.visible.values.single.title, 'Ana · #general · Home');
      expect(system.visible.values.single.body, 'Dinner at eight?');
    });

    test('a message with only files says so', () async {
      await notifier.arrived(_message(mention: true, body: ''));
      expect(system.visible.values.single.body, 'Sent a file');
    });

    test('the text can be hidden', () async {
      settings.value = settings.value.copyWith(hideText: true);
      await notifier.arrived(_message(mention: true));
      final notice = system.visible.values.single;
      expect('${notice.title} ${notice.body}', isNot(contains('Dinner')));
    });
  });

  group('one for each channel or thread', () {
    test('a newer message replaces the last one', () async {
      await notifier.arrived(_message(seq: 1, mention: true));
      await notifier.arrived(_message(seq: 2, mention: true));
      await notifier.arrived(_message(seq: 3, thread: 't', mention: true));
      expect(system.visible, hasLength(2));
    });

    test('reading clears it, but not when a newer message came', () async {
      await notifier.arrived(_message(seq: 5, mention: true));
      await notifier.read('general', 4);
      expect(system.visible, hasLength(1));
      await notifier.read('general', 5);
      expect(system.visible, isEmpty);
    });

    test('reading clears it even while it is still being shown', () async {
      system.slow = Completer();
      final showing = notifier.arrived(_message(seq: 5, mention: true));
      final reading = notifier.read('general', 5);
      system.slow!.complete();
      await Future.wait([showing, reading]);
      expect(system.visible, isEmpty);
    });

    test('deleting its message clears it, but an older one does not', () async {
      await notifier.arrived(_message(seq: 1, mention: true));
      await notifier.arrived(_message(seq: 2, mention: true));
      await notifier.deleted('message-1');
      expect(system.visible, hasLength(1));
      await notifier.deleted('message-2');
      expect(system.visible, isEmpty);
    });

    test('losing a channel clears it and its threads', () async {
      await notifier.arrived(_message(seq: 1, mention: true));
      await notifier.arrived(_message(seq: 2, thread: 't', mention: true));
      await notifier.arrived(_message(seq: 3, channel: 'other', mention: true));
      await notifier.lostChannel('general');
      expect(system.visible.values.single.title, contains('#other'));
    });

    test('signing out while a notification is being cleared', () async {
      system.slow = Completer();
      final done = [
        notifier.arrived(_message(seq: 1, mention: true)),
        notifier.deleted('message-1'),
        notifier.clearAll(),
      ];
      system.slow!.complete();
      await Future.wait(done);
      expect(system.visible, isEmpty);
      expect(notifier.working.value, isTrue);
    });

    test('the next person is not held to what the last one read', () async {
      await notifier.read('general', 10);
      await notifier.clearAll();
      expect(await shows(_message(seq: 5, mention: true)), isTrue);
    });

    test('ending the session clears everything', () async {
      await notifier.arrived(_message(seq: 1, mention: true));
      await notifier.arrived(_message(seq: 2, channel: 'other', mention: true));
      await notifier.clearAll();
      expect(system.visible, isEmpty);
    });

    test('clicking opens the newest message', () async {
      await notifier.arrived(_message(seq: 1, mention: true));
      await notifier.arrived(_message(seq: 2, mention: true));
      system.click(system.visible.keys.single);
      expect(opened.single.message.seq, 2);
    });
  });

  test('says when the system refuses, and recovers', () async {
    system.broken = true;
    await notifier.arrived(_message(seq: 1, mention: true));
    expect(notifier.working.value, isFalse);
    system.broken = false;
    await notifier.arrived(_message(seq: 2, mention: true));
    expect(notifier.working.value, isTrue);
    expect(system.visible, hasLength(1));
  });
}
