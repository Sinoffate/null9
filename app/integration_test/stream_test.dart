// Streaming without joining voice, with real pictures: a real Null9 server, a real media
// server, and the app from its session down. The README says how to run it.
// The server limits how fast people can sign up, so a test may have to wait.
@Timeout(Duration(minutes: 3))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:livekit_client/livekit_client.dart' show TrackSource;
import 'package:null9/api/models.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/cover.dart';
import 'package:null9/call/share_support.dart';
import 'package:null9/call/streaming.dart';
import 'package:null9/call/watching.dart';
import 'package:null9/state/timeline.dart';

import 'test_server.dart';
import 'watch_person.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late TestCall call;
  late List<WatchPerson> people;

  setUp(() async {
    call = await TestCall.create();
    people = [];
  });
  tearDown(() async {
    for (final person in people) {
      await person.service.leave();
      person.session.dispose();
    }
  });

  Future<WatchPerson> person({
    bool withSharePart = false,
    String? onCard,
  }) async {
    final one = await WatchPerson.start(
      await call.person(),
      withSharePart: withSharePart,
      onCard: onCard,
    );
    people.add(one);
    return one;
  }

  Future<void> join(WatchPerson one) async {
    await one.join(call.channel);
    await until(
      'they are in the call',
      () => one.service.state.value.isPrivate,
      () => '${one.service.state.value.notice} ${one.session.callNotice}',
    );
  }

  StreamState stateOf(WatchPerson one) => one.service.streaming.state.value;

  Future<Message> stream(WatchPerson one, {bool withSound = false}) async {
    final source = (await one.service.shareSources()).first;
    final made = await one.session.startStream(
      one.session.server!.channels.firstWhere((it) => it.id == call.channel),
      title: 'Hills',
      source: source,
      frameRate: 30,
      withSound: withSound,
    );
    await until(
      'the stream is on',
      () => stateOf(one).phase == StreamPhase.live && stateOf(one).isEncrypted,
      () => '${stateOf(one).phase} ${stateOf(one).notice}',
    );
    return made!;
  }

  Future<void> watch(WatchPerson one, WatchPerson sharer, Message made) async {
    await until(
      'there is something to watch',
      () => one.watching.canWatchStream(call.channel, made.id),
    );
    one.watching.watch(call.channel, sharer.id, streamId: made.id);
    await one.sees(sharer);
  }

  for (final withSharePart in [false, true]) {
    testWidgets(
      'nobody is in voice, from the ${withSharePart ? 'share part' : 'app'}',
      (tester) async {
        final sharer = await person(withSharePart: withSharePart);
        final viewer = await person();
        final inVoice = await person();
        await join(inVoice);
        final made = await stream(sharer);
        await watch(viewer, sharer, made);
        await watch(inVoice, sharer, made);
        for (final one in [sharer, viewer]) {
          expect(one.service.state.value.phase, CallPhase.idle);
        }
        // Whoever streams does not count as someone in the call.
        expect(inVoice.service.state.value.people, hasLength(1));
        expect(viewer.session.callers(call.channel).keys, [inVoice.id]);
        expect(
          {for (final one in sharer.own!.viewers) one.userId: one.isInCall},
          {viewer.id: false, inVoice.id: true},
        );
        if (!withSharePart) {
          final sent =
              (sharer.service.streaming as dynamic).room!.localParticipant!;
          expect(
            [for (final one in sent.trackPublications.values) one.source],
            [TrackSource.screenShareVideo],
          );
        }

        // The chat.
        viewer.session.openStream(made);
        sharer.session.openStream(made);
        await until('it is open', () => viewer.session.thread != null);
        await viewer.session.api.send(
          call.channel,
          body: 'Nice corner',
          nonce: PendingMessage.newNonce(),
          threadRootId: made.id,
        );
        await until(
          'it arrives',
          () => sharer.session.thread!.messages.any(
            (one) => one.body == 'Nice corner',
          ),
        );

        await sharer.session.streams.stop(made);
        await until(
          'it is over',
          () => viewer.watched.end == WatchEnd.over,
          viewer.describe,
        );
        await until(
          'the list says so',
          () => viewer.session.streams.find(made.id)?.streamEndedAt != null,
        );
        expect(sharer.own, isNull);
        expect(viewer.session.thread!.root!.id, made.id);
      },
      skip: withSharePart && sharePart == null,
    );
  }

  for (final withSharePart in [false, true]) {
    testWidgets(
      'the pause card covers it, from the ${withSharePart ? 'share part' : 'app'}',
      (tester) async {
        final sharer = await person(withSharePart: withSharePart);
        final viewer = await person();
        final made = await stream(sharer);
        await watch(viewer, sharer, made);
        await viewer.pointsFor(sharer);
        sharer.service.streaming.cover(
          const Cover(color: CoverColor(200, 30, 90)),
        );
        await until('it is covered', () => stateOf(sharer).covering.isDone);
        expect(
          stateOf(sharer).covering,
          withSharePart ? Covering.shown : Covering.stopped,
        );
        await until(
          'viewers are told',
          () => viewer.watched.isPausedBySharer == !withSharePart,
        );
        expect(await viewer.dotArrives(sharer), isFalse);
        // Voice comes and goes, and changes nothing about it.
        await join(sharer);
        expect(stateOf(sharer).covering.isDone, isTrue);
        expect(viewer.watched.isPausedBySharer, !withSharePart);
        await sharer.session.leaveCall();
        expect(stateOf(sharer).covering.isDone, isTrue);

        sharer.service.streaming.cover(null);
        await until('it is back', () => !viewer.watched.isPausedBySharer);
        await viewer.sees(sharer);
        expect(stateOf(sharer).covering, Covering.off);
        expect(await viewer.dotArrives(sharer), isTrue);
      },
      skip: withSharePart && sharePart == null,
    );
  }

  testWidgets('a graphics card encodes it until the processor takes over', (
    tester,
  ) async {
    final sharer = await person(onCard: cardFor(15));
    final viewer = await person();
    final made = await stream(sharer);
    expect(stateOf(sharer).encoder, ShareEncoder.nvenc);
    await watch(viewer, sharer, made);
    await until(
      'the processor takes over',
      () => stateOf(sharer).encoder == ShareEncoder.processor,
    );
    await viewer.sees(sharer);
    expect(stateOf(sharer).streamId, made.id);
  }, skip: sharePart == null);

  testWidgets('the app captures it if that does not work on the card', (
    tester,
  ) async {
    final sharer = await person(onCard: cardThatFails());
    final viewer = await person();
    final made = await stream(sharer);
    expect(stateOf(sharer).encoder, ShareEncoder.processor);
    await watch(viewer, sharer, made);
    await sharer.session.streams.stop(made);
    expect(stateOf(sharer).notice, isNull);
  });

  testWidgets('it goes on when its sender joins voice and leaves again', (
    tester,
  ) async {
    final sharer = await person();
    final viewer = await person();
    final made = await stream(sharer);
    await watch(viewer, sharer, made);
    await join(sharer);
    await viewer.expectPictures();
    expect(stateOf(sharer).streamId, made.id);
    // One at a time.
    await expectLater(sharer.share(), throwsA(isA<CallException>()));
    await sharer.session.leaveCall();
    await until(
      'they are out of the call',
      () => sharer.service.state.value.phase == CallPhase.idle,
    );
    await viewer.expectPictures();
    expect(stateOf(sharer).streamId, made.id);
    expect(viewer.session.streams.find(made.id)!.streamEndedAt, isNull);
  });

  testWidgets('a share in a call is a stream with a chat too', (tester) async {
    final sharer = await person();
    final viewer = await person();
    await join(sharer);
    Future<Message> share() async {
      final before = {
        for (final one
            in viewer.session.streams.of(viewer.session.serverId)!.running)
          one.id,
      };
      await sharer.share();
      late Message made;
      await until('it is in the list', () {
        final all = viewer.session.streams.of(viewer.session.serverId)!.running;
        final found = all.where((one) => !before.contains(one.id)).firstOrNull;
        if (found != null) made = found;
        return found != null;
      });
      expect(made.authorId, sharer.id);
      expect(sharer.session.streams.isOnThisDevice(made), isTrue);
      return made;
    }

    Future<void> untilOver(Message made) => until(
      'the list says that it is over',
      () => viewer.session.streams.find(made.id)?.streamEndedAt != null,
    );

    final first = await share();
    await watch(viewer, sharer, first);
    expect(viewer.watched.streamId, first.id);
    expect(viewer.service.state.value.phase, CallPhase.idle);
    viewer.session.openStream(first);
    await until('the chat is open', () => viewer.session.thread != null);
    await viewer.session.api.send(
      call.channel,
      body: 'Nice corner',
      nonce: PendingMessage.newNonce(),
      threadRootId: first.id,
    );
    await sharer.service.stopShare();
    await untilOver(first);

    // From the streams page.
    final second = await share();
    await sharer.session.streams.stop(second);
    await untilOver(second);
    expect(sharer.service.state.value.shares, isEmpty);

    // Unlike one from the streams page, it does not outlast the call.
    final third = await share();
    await sharer.session.leaveCall();
    await untilOver(third);
  });

  testWidgets('it goes on over a new connection', (tester) async {
    final sharer = await person();
    final viewer = await person();
    final made = await stream(sharer);
    await watch(viewer, sharer, made);
    // As when the media server restarts.
    await (sharer.service.streaming as dynamic).room!.disconnect();
    await until(
      'it is back',
      () => stateOf(sharer).phase == StreamPhase.live,
      () => '${stateOf(sharer).phase} ${stateOf(sharer).notice}',
    );
    await viewer.sees(sharer);
  });

  testWidgets('its sound goes along, also over a new connection', (
    tester,
  ) async {
    final sharer = await person();
    final viewer = await person();
    final inVoice = await person();
    await join(inVoice);
    final made = await stream(sharer, withSound: true);
    Future<void> hear() async {
      for (final one in [viewer, inVoice]) {
        await until(
          'there is sound',
          () => one.watched.hasSound,
          () => '${stateOf(sharer).soundNotice}',
        );
      }
      final heard = inVoice.soundOf(inVoice.service.room, isShare: true)!;
      await untilMoreThan(
        heard,
        'totalSamplesReceived',
        await countOf(heard, 'totalSamplesReceived'),
      );
      expect(stateOf(sharer).hasSound, isTrue);
      expect(stateOf(sharer).soundNotice, isNull);
    }

    await watch(viewer, sharer, made);
    await watch(inVoice, sharer, made);
    await hear();
    // The microphone has nothing to do with it.
    final sent = (sharer.service.streaming as dynamic).room!.localParticipant!;
    expect(
      {for (final one in sent.trackPublications.values) one.source},
      {TrackSource.screenShareVideo, TrackSource.screenShareAudio},
    );

    await (sharer.service.streaming as dynamic).room!.disconnect();
    await until('it stops', () => !viewer.watched.hasSound);
    await until('it is back', () => stateOf(sharer).phase == StreamPhase.live);
    await hear();
  });

  // From the program that uses the graphics card, and from the one that shares under
  // Wayland.
  for (final onCard in [true, false]) {
    final where = onCard ? 'of the graphics card' : 'under Wayland';
    Future<WatchPerson> sharing() =>
        onCard ? person(onCard: cardFor(600)) : person(withSharePart: true);

    testWidgets('the sound goes along from the program $where', (tester) async {
      final sharer = await sharing();
      final viewer = await person();
      final inVoice = await person();
      await join(inVoice);
      final made = await stream(sharer, withSound: true);
      if (onCard) expect(stateOf(sharer).encoder, ShareEncoder.nvenc);
      await watch(viewer, sharer, made);
      await watch(inVoice, sharer, made);
      for (final one in [viewer, inVoice]) {
        await until(
          'there is sound',
          () => one.watched.hasSound,
          () => '${stateOf(sharer).soundNotice}',
        );
      }
      final heard = inVoice.soundOf(inVoice.service.room, isShare: true)!;
      await untilMoreThan(
        heard,
        'totalSamplesReceived',
        await countOf(heard, 'totalSamplesReceived'),
      );
      expect(stateOf(sharer).hasSound, isTrue);
      expect(stateOf(sharer).soundNotice, isNull);
    }, skip: sharePart == null);
  }

  for (final onCard in [false, true]) {
    testWidgets('a moderator who mutes someone ends the sound of their stream'
        '${onCard ? ', also from the graphics card' : ''}', (tester) async {
      final sharer = onCard
          ? await person(onCard: cardFor(600))
          : await person();
      final viewer = await person();
      final made = await stream(sharer, withSound: true);
      await watch(viewer, sharer, made);
      await until('there is sound', () => viewer.watched.hasSound);
      await call.moderate('PUT', sharer.id, 'mute');
      await until('it ends', () => !viewer.watched.hasSound);
      await until(
        'they are told',
        () => stateOf(sharer).soundNotice != null,
        () => '${stateOf(sharer).phase} ${stateOf(sharer).notice}',
      );
      await viewer.sees(sharer);
      expect(stateOf(sharer).hasSound, isFalse);
    }, skip: onCard && sharePart == null);
  }

  testWidgets('it goes on while the Null9 server is away', (tester) async {
    final sharer = await person();
    final viewer = await person();
    final made = await stream(sharer);
    await watch(viewer, sharer, made);
    for (final one in [sharer, viewer]) {
      one
        ..hasServer = false
        ..socket!.close();
    }
    await Future<void>.delayed(const Duration(seconds: 4));
    await viewer.expectPictures();
    for (final one in [sharer, viewer]) {
      one.hasServer = true;
    }
    await until(
      'everyone is back',
      () => [
        sharer,
        viewer,
      ].every((one) => one.session.liveStatus.value.isConnected),
    );
    await viewer.expectPictures();
  });
}
