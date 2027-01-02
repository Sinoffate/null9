// A real call with a guest: a real Null9 server, a real media server and real sound. The
// README says how to run it, under `private_call_test.dart`.
// The server limits how fast people can sign up, so a test may have to wait.
@Timeout(Duration(minutes: 3))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:livekit_client/livekit_client.dart' show RemoteTrack;
import 'package:null9/api/http_null9_api.dart';
import 'package:null9/api/live_updates.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/livekit_call_service.dart';
import 'package:null9/guests/guest_visit.dart';
import 'package:null9/guests/models.dart';
import 'package:null9/state/known_devices.dart';
import 'package:null9/state/session.dart';
import 'package:null9/voice_input/voice_settings.dart';

import '../test/fake_secret_store.dart';
import '../test/fake_voice.dart';
import 'test_server.dart';

Future<void> _until(
  String what,
  Future<bool> Function() isTrue, {
  int seconds = 20,
}) async {
  final deadline = DateTime.now().add(Duration(seconds: seconds));
  while (!await isTrue()) {
    if (DateTime.now().isAfter(deadline)) fail('Timed out waiting until $what');
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

/// Whether [who] is in a private call with [others] other people, and hears each of them
/// who is not muted.
bool _hears(LiveKitCallService who, int others) {
  final state = who.state.value;
  return state.phase == CallPhase.inCall &&
      state.isPrivate &&
      state.people.length == others + 1 &&
      state.people.every((person) => person.isMuted || person.isEncrypted);
}

/// How loud the sound was, all together, that [who] could decrypt from the other person.
Future<double> _heardBy(LiveKitCallService who) async {
  final track = who
      .room
      ?.remoteParticipants
      .values
      .firstOrNull
      ?.audioTrackPublications
      .firstOrNull
      ?.track;
  final reports = await (track as RemoteTrack?)?.receiver?.getStats() ?? [];
  final sound = reports.where((one) => one.type == 'inbound-rtp').firstOrNull;
  return (sound?.values['totalAudioEnergy'] as num? ?? 0).toDouble();
}

Future<void> _untilSound(String what, LiveKitCallService who) async {
  final before = await _heardBy(who);
  await _until(what, () async => await _heardBy(who) > before);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final address = ServerAddress.parse('http://$testServer');
  // Whatever is heard opens the microphone, so that the sound never stops.
  const always = VoiceSettings(threshold: 0);
  late TestCall call;
  late Session ann;
  late LiveKitCallService ofAnn;
  late LiveKitCallService ofGuest;
  late FakeSecretStore kept;

  setUp(() async {
    call = await TestCall.create();
    ofAnn = LiveKitCallService();
    ofGuest = LiveKitCallService();
    kept = FakeSecretStore();
    final api = HttpNull9Api(address)..token = call.ownerToken;
    ann = Session(
      knownDevices: KnownDevices(null),
      address: address,
      api: api,
      account: await api.me(),
      connectLive: () => connectLive(address, call.ownerToken),
      voice: voiceFor(ofAnn, settings: always),
      onEnded: (end) => fail('$end'),
    )..start();
    await _until(
      'the member is connected',
      () async => ann.liveStatus.value.isConnected && ann.server != null,
    );
    ann.selectServer(call.server);
    await _until(
      'the channel is there',
      () async => ann.voiceChannels.any((one) => one.id == call.channel),
    );
  });
  tearDown(() async {
    await ofGuest.leave();
    await ofAnn.leave();
    ann.dispose();
  });

  GuestVisit visitWith(String link) {
    final visit = GuestVisit(
      GuestLink.read(link)!,
      VisitTools(
        makeApi: HttpNull9Api.new,
        connect: connectGuest,
        voice: voiceFor(ofGuest, settings: always),
        store: kept,
        makeRoom: () async {},
      ),
    );
    addTearDown(visit.dispose);
    return visit;
  }

  Future<NewGuestPass> makePass({bool maySpeak = true}) => ann.api.permissions
      .makeGuestPass(call.channel, minutes: 60, maxUses: 1, maySpeak: maySpeak);

  /// A member and a guest in one call.
  Future<GuestVisit> meet(NewGuestPass pass) async {
    final visit = visitWith('http://$testServer/guest#${pass.code}');
    await visit.goOn();
    expect(visit.problem, VisitProblem.nobodyThere);

    await ann.joinCall(
      ann.voiceChannels.firstWhere((one) => one.id == call.channel),
    );
    await _until('the member is in', () async => _hears(ofAnn, 0));
    await _until('the guest may come', () async => visit.problem == null);
    expect(visit.offer!.channelName, 'talk');
    await visit.join('Lou');
    expect(visit.problem, isNull);
    await _until(
      'they share the keys of the call',
      () async =>
          _hears(ofAnn, 1) &&
          _hears(ofGuest, 1) &&
          ofAnn.state.value.code == ofGuest.state.value.code,
    );
    return visit;
  }

  testWidgets('a guest joins muted, talks with a member and leaves', (
    tester,
  ) async {
    final visit = await meet(await makePass());
    expect(ofGuest.state.value.code, ofAnn.state.value.code);
    expect(ofGuest.state.value.isMuted, isTrue);
    final id = visit.stay!.userId;
    await _until(
      'the member sees whose guest it is',
      () async => ann.guestSignOf(id)?.host == 'ann',
    );
    expect(ann.nameOf(id), 'Lou');
    expect(kept.saved, isNotNull);

    await _untilSound('the guest hears the member', ofGuest);
    final muted = await _heardBy(ofAnn);
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(await _heardBy(ofAnn), muted, reason: 'the guest is still muted');
    await ofAnn.setMuted(true);
    await ofGuest.setMuted(false);
    await _untilSound('the member hears the guest', ofAnn);

    final before = ofAnn.state.value.code;
    final stay = visit.stay!;
    await visit.leave();
    expect(visit.end, VisitEnd.left);
    expect(visit.stillWorks, isFalse);
    expect(kept.saved, isNull);
    await _until('the member is alone', () async => _hears(ofAnn, 0));
    expect(ofAnn.state.value.code, isNot(before));
    // What the guest had opens nothing any more.
    await expectLater(connectGuest(address, stay.token), throwsA(anything));
    final again = HttpNull9Api(address)..token = stay.token;
    addTearDown(again.close);
    await expectLater(
      again.guests.call(),
      throwsA(
        isA<ApiException>().having(
          (error) => error.problem,
          'problem',
          ApiProblem.signedOut,
        ),
      ),
    );
  });

  testWidgets('a guest who may only listen can not speak', (tester) async {
    await meet(await makePass(maySpeak: false));
    expect(ofGuest.state.value.maySpeak, isFalse);
    await _untilSound('the guest hears the member', ofGuest);
    await expectLater(ofGuest.setMuted(false), throwsA(isA<CallException>()));
    expect(ofGuest.state.value.isMuted, isTrue);
    expect(ofGuest.room!.localParticipant!.audioTrackPublications, isEmpty);
  });

  testWidgets('a member ends the pass, and the guest is out at once', (
    tester,
  ) async {
    final pass = await makePass();
    final visit = await meet(pass);
    await ann.api.permissions.endGuestPass(call.channel, pass.pass.id);
    await _until('the guest is out', () async => visit.isOver);
    expect(visit.end, VisitEnd.ended);
    expect(kept.saved, isNull);
    await _until('the member is alone', () async => _hears(ofAnn, 0));
    await _until(
      'the guest left the media server',
      () async => ofGuest.state.value.phase == CallPhase.idle,
    );
  });

  testWidgets('a guest has to go when every member has left', (tester) async {
    final visit = await meet(await makePass());
    await ann.leaveCall();
    await _until('the guest is told', () async => visit.notice is IsAlone);
    await _until('the guest is out', () async => visit.isOver, seconds: 90);
    expect(visit.end, VisitEnd.alone);
    expect(kept.saved, isNull);
  });

  testWidgets('a member whose app is from before guests shares the keys too', (
    tester,
  ) async {
    final visit = await meet(await makePass());
    final member = await call.person();
    addTearDown(member.disconnect);
    final service = LiveKitCallService();
    addTearDown(service.leave);
    await service.join(await member.access());
    await _until(
      'all three share the keys of the call',
      () async => _hears(ofAnn, 2) && _hears(ofGuest, 2) && _hears(service, 2),
    );
    expect(service.state.value.code, ofGuest.state.value.code);
    expect(visit.step, VisitStep.inCall);
  });
}
