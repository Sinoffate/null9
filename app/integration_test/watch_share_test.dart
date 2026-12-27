// Watching shares with real pictures: a real Null9 server, a real media server, and the
// app from its session down. The README says how to run it. The numbers in the names are
// those of "How it is tested" in docs/watch-keys.md.
// The server limits how fast people can sign up, so a test may have to wait.
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:livekit_client/livekit_client.dart' show RemoteTrack;
import 'package:null9/api/http_null9_api.dart';
import 'package:null9/api/live_updates.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/livekit_call_service.dart';
import 'package:null9/call/share_support.dart';
import 'package:null9/call/watching.dart';
import 'package:null9/call/watching_shares.dart';
import 'package:null9/state/known_devices.dart';
import 'package:null9/state/session.dart';
import 'package:null9/voice_input/voice_settings.dart';

import '../test/fake_voice.dart';
import 'test_server.dart';

Future<void> _until(
  String what,
  bool Function() isTrue, [
  String Function()? seen,
]) async {
  final deadline = DateTime.now().add(const Duration(seconds: 25));
  while (!isTrue()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting until $what. ${seen?.call() ?? ''}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

/// The share part with a made-up picture. Its README says how to build it.
final _sharePart = Platform.environment['NULL9_SHARE_PART'];

/// One person with the whole app but its screens.
class _Person {
  _Person(this.session, this.service);

  final Session session;
  final LiveKitCallService service;

  String get id => session.account.id;
  WatchingShares get watching => service.watching;
  OwnShareState? get own => watching.state.value.own;
  WatchedShare get watched => watching.state.value.watched.single;

  Future<void> join(String channel) => session.joinCall(
    session.server!.channels.firstWhere((one) => one.id == channel),
  );

  Future<void> share() async {
    final source = (await service.shareSources()).first;
    await service.startShare(source, frameRate: 30);
    await _until(
      'the share is sent',
      () => service.state.value.shares.any((one) => one.isEncrypted),
      () => '${service.state.value.shareNotice}',
    );
  }

  Future<void> watch(_Person sharer, String channel) async {
    // The server tells everyone about the share a moment after it starts.
    await _until(
      'there is something to watch',
      () =>
          session.callers(channel)[sharer.id]?.watchGroups.isNotEmpty ?? false,
    );
    watching.watch(channel, sharer.id);
    await sees(sharer);
  }

  Future<void> sees(_Person sharer) async {
    await _until('there is a picture', () => watched.hasPicture, _describe);
    await expectPictures();
  }

  String _describe() => watching.state.value.watched
      .map((one) => '${one.phase} ${one.end} ${one.hasPicture}')
      .join(', ');

  /// How many pictures of the share this person has decoded.
  Future<num> pictures() async {
    final track = watching.trackOf(watched);
    final reports = await (track as RemoteTrack?)?.receiver?.getStats() ?? [];
    return reports
                .where((report) => report.type == 'inbound-rtp')
                .firstOrNull
                ?.values['framesDecoded']
            as num? ??
        0;
  }

  /// Waits until this person sees something new.
  Future<void> expectPictures() async {
    var before = await pictures();
    for (var i = 0; i < 150; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final now = await pictures();
      if (now < before) before = now; // It comes over another connection now.
      if (now > before + 5) return;
    }
    fail('Nothing new arrives. ${_describe()}');
  }

  Set<String> get viewersOfOwn => {
    for (final one in own?.viewers ?? const <ShareDevice>[]) one.userId,
  };
  Set<String> get viewersOfWatched => {
    for (final one in watched.viewers) one.userId,
  };
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late TestCall call;
  late List<_Person> people;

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

  Future<_Person> person({bool withSharePart = false}) async {
    final made = await call.person();
    // Only the app's own connection may speak for them.
    await made.disconnect();
    final service = withSharePart
        ? LiveKitCallService(
            sharePart: _sharePart,
            shareSupport: const ShareSupport(
              screens: true,
              windows: true,
              desktopAsks: true,
              desktopOffers: true,
            ),
          )
        : LiveKitCallService();
    final address = ServerAddress.parse('http://$testServer');
    final api = HttpNull9Api(address)..token = made.token;
    final session = Session(
      knownDevices: KnownDevices(null),
      address: address,
      api: api,
      account: await api.me(),
      connectLive: () => connectLive(address, made.token),
      voice: voiceFor(service, settings: const VoiceSettings(threshold: 0)),
      onEnded: (end) => fail('$end'),
    );
    final person = _Person(session, service);
    people.add(person);
    session.start();
    await _until(
      'the app is connected',
      () => session.liveStatus.value.isConnected && session.server != null,
    );
    return person;
  }

  Future<_Person> inCall({bool withSharePart = false}) async {
    final one = await person(withSharePart: withSharePart);
    await one.join(call.channel);
    await _until(
      'they are in the call',
      () => one.service.state.value.isPrivate,
      () => '${one.service.state.value.notice} ${one.session.callNotice}',
    );
    return one;
  }

  for (final withSharePart in [false, true]) {
    group(
      withSharePart ? 'from the share part,' : 'from the app,',
      () {
        testWidgets('people in the call and outside it see a share', (
          tester,
        ) async {
          final sharer = await inCall(withSharePart: withSharePart);
          final inside = await inCall();
          final outside = await person();
          await sharer.share();
          await inside.watch(sharer, call.channel);
          await outside.watch(sharer, call.channel);

          final everyone = {inside.id, outside.id};
          await _until(
            'all have the same list',
            () =>
                [
                  sharer.viewersOfOwn,
                  inside.viewersOfWatched,
                  outside.viewersOfWatched,
                ].every(
                  (one) =>
                      '${one.toList()..sort()}' ==
                      '${everyone.toList()..sort()}',
                ),
          );
          // They watch, but are not in the call.
          expect(outside.service.state.value.phase, CallPhase.idle);
          for (final one in [sharer, inside]) {
            expect(one.service.state.value.people, hasLength(2));
          }
          final shown = {
            for (final one in sharer.own!.viewers) one.userId: one.isInCall,
          };
          expect(shown, {inside.id: true, outside.id: false});

          // Taking someone out does not touch the others.
          sharer.watching.takeOut(outside.id);
          await _until(
            'they are out',
            () => outside.watched.end == WatchEnd.takenOut,
            outside._describe,
          );
          expect(outside.watched.hasPicture, isFalse);
          await _until(
            'the list says so',
            () => sharer.viewersOfOwn.length == 1,
          );
          await inside.expectPictures();
          expect(inside.service.state.value.people, hasLength(2));

          await sharer.service.stopShare();
          await _until(
            'it is over',
            () => inside.watched.end == WatchEnd.over,
            inside._describe,
          );
          expect(sharer.own, isNull);
        });

        testWidgets('a viewer comes into the call and leaves it again', (
          tester,
        ) async {
          final sharer = await inCall(withSharePart: withSharePart);
          final viewer = await person();
          await sharer.share();
          await viewer.watch(sharer, call.channel);
          await viewer.join(call.channel);
          await _until(
            'they are in the call',
            () => viewer.service.state.value.isPrivate,
          );
          await viewer.sees(sharer);
          await _until(
            'the sharer sees that',
            () => sharer.own!.viewers.every((one) => one.isInCall),
          );
          await viewer.session.leaveCall();
          await _until(
            'they are out of the call',
            () => viewer.service.state.value.phase == CallPhase.idle,
          );
          await viewer.sees(sharer);
          await _until(
            'the sharer sees that',
            () => sharer.own!.viewers.every((one) => !one.isInCall),
          );
        });
      },
      skip: withSharePart && _sharePart == null
          ? 'NULL9_SHARE_PART is not set.'
          : false,
    );
  }

  testWidgets('someone in another call watches too', (tester) async {
    final sharer = await inCall();
    final attic = await call.anotherChannel();
    final viewer = await person();
    await _until(
      'they know the channel',
      () => viewer.session.server!.channels.any((one) => one.id == attic),
    );
    await viewer.join(attic);
    await sharer.share();
    await viewer.watch(sharer, call.channel);
    expect(viewer.service.state.value.isPrivate, isTrue);
    expect(viewer.session.callChannel!.id, attic);
    // Nobody hears more than their own call.
    expect(viewer.service.state.value.people, hasLength(1));
    expect(sharer.service.state.value.people, hasLength(1));
  });

  testWidgets('a share ends with the call of whoever shares', (tester) async {
    final sharer = await inCall();
    final viewer = await person();
    await sharer.share();
    await viewer.watch(sharer, call.channel);
    await sharer.session.leaveCall();
    await _until(
      'it is over',
      () => viewer.watched.end != null,
      viewer._describe,
    );
    expect(viewer.watched.hasPicture, isFalse);
    expect(sharer.own, isNull);
  });
}
