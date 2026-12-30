// Shares the screen of an Android phone or emulator in a real call. phone_share.py starts this
// and presses what the person would press. See ../README.md.
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:null9/call/call_access.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/livekit_call_service.dart';
import 'package:null9/call/phone_screen.dart';

const _server = String.fromEnvironment('NULL9_TEST_SERVER');
const _tokens = [
  String.fromEnvironment('NULL9_TEST_TOKEN_A'),
  String.fromEnvironment('NULL9_TEST_TOKEN_B'),
];

/// Tells phone_share.py what to do now.
void _ask(String what) => debugPrint('PLEASE $what');

Future<void> _until(String what, FutureOr<bool> Function() isTrue) async {
  final deadline = DateTime.now().add(const Duration(seconds: 60));
  while (!await isTrue()) {
    if (DateTime.now().isAfter(deadline)) fail('Timed out waiting until $what');
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
}

/// Joins a call. Closing a track that has just ended fails on Android, long after the kit has
/// returned. That is harmless, but the test would count it.
Future<void> _join(LiveKitCallService person, String token) {
  final joined = Completer<void>();
  final test = Zone.current;
  runZonedGuarded(
    () => unawaited(
      person
          .join(
            CallAccess.parse(
              server: _server,
              token: token,
              testKey: 'phone-share-test-key',
            ),
          )
          .then(joined.complete, onError: joined.completeError),
    ),
    (error, stack) {
      if (error case PlatformException(
        message: 'MediaStreamTrack has been disposed.',
      )) {
        return;
      }
      test.handleUncaughtError(error, stack);
    },
  );
  return joined.future;
}

Map<dynamic, dynamic> _short(Map<dynamic, dynamic> report) => {
  for (final MapEntry(:key, :value) in report.entries)
    if (RegExp(
      '^(frame|key|packets(Sent|Rec)|pli|nack|qualityLim.*n\$|enc.*Impl|active|width|height)',
    ).hasMatch('$key'))
      key: value,
};

extension on LiveKitCallService {
  VideoTrack? get _picture => room?.remoteParticipants.values
      .expand((person) => person.videoTrackPublications)
      .firstOrNull
      ?.track;

  /// The report on the picture that comes in.
  Future<Map<dynamic, dynamic>> pictureReport() async =>
      (await (_picture as RemoteVideoTrack?)?.receiver?.getStats() ?? const [])
          .where((report) => report.type == 'inbound-rtp')
          .firstOrNull
          ?.values ??
      const {};

  Future<bool> seesPicture(bool Function(num width, num height) fits) async =>
      switch (await pictureReport()) {
        {'frameWidth': final num width, 'frameHeight': final num height} =>
          fits(width, height),
        _ => false,
      };

  /// How much sound has come in.
  Future<num> soundPackets() async {
    final track = room!.remoteParticipants.values
        .expand((person) => person.audioTrackPublications)
        .first
        .track!;
    final report = (await track.receiver!.getStats()).firstWhere(
      (report) => report.type == 'inbound-rtp',
    );
    debugPrint(
      'HEARD ${{
        for (final key in ['packetsReceived', 'totalAudioEnergy', 'audioLevel']) key: report.values[key],
      }}',
    );
    return report.values['packetsReceived'] as num;
  }

  /// How many different colors there are in the picture. A blank one has a single one.
  Future<int> colors() async {
    final file = await _picture!.mediaStreamTrack.captureFrame();
    final codec = await ui.instantiateImageCodec(file.asUint8List());
    final image = (await codec.getNextFrame()).image;
    final pixels = (await image.toByteData())!.buffer.asUint32List();
    return {for (var i = 0; i < pixels.length; i += 97) pixels[i]}.length;
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  late LiveKitCallService a;
  late LiveKitCallService b;

  setUpAll(() async {
    _ask('allow');
    await Future<void>.delayed(const Duration(seconds: 5));
  });

  setUp(() async {
    a = LiveKitCallService();
    b = LiveKitCallService();
    await _join(a, _tokens[0]);
    await _join(b, _tokens[1]);
    await _until(
      'both are in the call',
      () =>
          a.state.value.people.length == 2 && b.state.value.people.length == 2,
    );
  });

  tearDown(() async {
    await a.leave();
    await b.leave();
  });

  Future<void> share({String answer = 'agree'}) async {
    final source = (await a.shareSources()).first;
    _ask(answer);
    await a.startShare(source, frameRate: 30, height: 720, maxKbps: 4000);
  }

  Future<void> shareAndSee({String answer = 'agree'}) async {
    await share(answer: answer);
    await _until(
      'b sees the share',
      () => b.state.value.shares.any((share) => share.isEncrypted),
    );
    var looks = 0;
    await _until('b gets a picture held upright, of 720 columns', () async {
      if (++looks % 25 == 0) {
        final sent = a.room!.localParticipant!.videoTrackPublications.first;
        debugPrint(
          'COMES ${_short(await b.pictureReport())}\n'
          'GOES ${[for (final report in await sent.track!.sender!.getStats())
            if (report.type == 'outbound-rtp' || report.type == 'media-source') _short(report.values)]}',
        );
      }
      return b.seesPicture((width, height) => height > width && width == 720);
    });
  }

  Future<void> expectEnd(String? why) async {
    await _until('the share ends', () => a.state.value.shares.isEmpty);
    await _until('b sees that', () => b.state.value.shares.isEmpty);
    expect(a.state.value.shareNotice, why);
    expect(a.state.value.phase, CallPhase.inCall);
  }

  testWidgets('shows the screen, also of other apps and turned', (
    tester,
  ) async {
    await shareAndSee();
    await _until('the picture is not blank', () async => await b.colors() > 5);
    _ask('home');
    await Future<void>.delayed(const Duration(seconds: 5));
    final before = await b.pictureReport();
    _ask('move');
    await Future<void>.delayed(const Duration(seconds: 10));
    final after = await b.pictureReport();
    final frames =
        (after['framesDecoded'] as num) - (before['framesDecoded'] as num);
    debugPrint('MEASURED ${frames / 10} frames a second beside other apps');
    // An emulator draws and encodes on the processor, so this says little about a phone.
    expect(frames, greaterThan(5));
    _ask('sideways');
    await _until(
      'the picture is wider than high',
      () => b.seesPicture((width, height) => width > height && height == 720),
    );
    _ask('upright');
    await _until(
      'the picture is upright again',
      () => b.seesPicture((width, height) => height > width && width == 720),
    );
    _ask('open');
    await a.stopShare();
    await expectEnd(null);
  }, timeout: const Timeout(Duration(minutes: 3)));

  testWidgets('shares a single app, and the others still hear the person', (
    tester,
  ) async {
    if (!await PhoneScreen.canBeOneApp()) {
      return markTestSkipped('Android has no such choice here');
    }
    await shareAndSee(answer: 'agree to one app');
    await _until('the picture is not blank', () async => await b.colors() > 5);
    _ask('expect a microphone');
    await Future<void>.delayed(const Duration(seconds: 10));
    final before = await b.soundPackets();
    await Future<void>.delayed(const Duration(seconds: 5));
    expect(await b.soundPackets(), greaterThan(before));
    _ask('open');
    await a.stopShare();
    await expectEnd(null);
  }, timeout: const Timeout(Duration(minutes: 3)));

  testWidgets(
    'shares nothing if the person refuses, and can share after that',
    (tester) async {
      await share(answer: 'refuse');
      expect(a.state.value.shares, isEmpty);
      await shareAndSee();
      await a.stopShare();
      await expectEnd(null);
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  testWidgets('ends with the button in the notification', (tester) async {
    await shareAndSee();
    _ask('stop');
    await expectEnd(null);
  }, timeout: const Timeout(Duration(minutes: 3)));

  testWidgets('ends with the screen', (tester) async {
    await shareAndSee();
    _ask('lock');
    await expectEnd('Your share ended, because the screen turned off.');
    _ask('unlock');
    await Future<void>.delayed(const Duration(seconds: 5));
    await shareAndSee();
    await a.stopShare();
    await expectEnd(null);
  }, timeout: const Timeout(Duration(minutes: 3)));

  testWidgets('ends with the call', (tester) async {
    await shareAndSee();
    await a.leave();
    _ask('expect no service');
    await Future<void>.delayed(const Duration(seconds: 8));
  }, timeout: const Timeout(Duration(minutes: 3)));

  testWidgets('closes everything when the server ends the call', (
    tester,
  ) async {
    await shareAndSee();
    // The server lets each person in only once.
    final again = LiveKitCallService();
    addTearDown(again.leave);
    await _join(again, _tokens[0]);
    await _until('the first call ends', () => a.room == null);
    expect(a.state.value.phase, isNot(CallPhase.inCall));
    _ask('expect no service');
    await Future<void>.delayed(const Duration(seconds: 8));
  }, timeout: const Timeout(Duration(minutes: 3)));
}
