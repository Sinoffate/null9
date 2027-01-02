import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/livekit_call_service.dart';
import 'package:null9/call/phone_call.dart';
import 'package:null9/call/phone_screen.dart';
import 'package:null9/call/share_support.dart';
import 'package:null9/call/viewer_voice.dart';
import 'package:null9/call/watching.dart';

/// Stands in for Android and for the media library.
class _Phone {
  _Phone() {
    _messenger
      ..setMockMethodCallHandler(_share, (call) async {
        calls.add(call.method);
        if (call.method == 'start') return answer();
        return null;
      })
      ..setMockMethodCallHandler(_background, (call) async {
        if (call.method == 'call') told.add(call.arguments as String);
        if (call.method == 'listening') listening.add(call.arguments as bool);
        return null;
      })
      ..setMockMethodCallHandler(_media, (call) async {
        if (call.method != 'initialize') calls.add(call.method);
        return switch (call.method) {
          'createLocalMediaStream' => {'streamId': 'stream'},
          'mediaStreamGetTracks' => {
            'audioTracks': <Object>[],
            'videoTracks': [
              {
                'id': 'track',
                'label': 'track',
                'kind': 'video',
                'enabled': true,
              },
            ],
          },
          _ => null,
        };
      });
    addTearDown(() {
      _messenger
        ..setMockMethodCallHandler(_share, null)
        ..setMockMethodCallHandler(_background, null)
        ..setMockMethodCallHandler(_media, null);
    });
  }

  static const _share = MethodChannel('null9/share');
  static const _background = MethodChannel('null9/background');
  static const _media = MethodChannel('FlutterWebRTC.Method');
  static final _messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  final calls = <String>[];

  /// What Android was told about the call.
  final told = <String>[];

  /// What it was told about the sound of a stream without its picture.
  final listening = <bool>[];

  /// What Android says to "start": the id of the track, or null if the person refused.
  FutureOr<String?> Function() answer = () => 'track';

  Future<void> end(String track, String why) =>
      _messenger.handlePlatformMessage(
        _share.name,
        _share.codec.encodeMethodCall(
          MethodCall('ended', {'track': track, 'why': why}),
        ),
        (_) {},
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('captures once the person has agreed', () async {
    final phone = _Phone();
    final screen = await PhoneScreen.open();
    expect(screen!.track.id, 'track');
    expect(phone.calls, [
      'createLocalMediaStream',
      'start',
      'mediaStreamGetTracks',
    ]);
  });

  test('gives nothing if the person refuses, and leaves nothing', () async {
    final phone = _Phone()..answer = () => null;
    expect(await PhoneScreen.open(), isNull);
    expect(phone.calls.last, 'streamDispose');
  });

  test('leaves nothing if Android fails', () async {
    final phone = _Phone()
      ..answer = () => throw PlatformException(code: 'failed');
    await expectLater(PhoneScreen.open(), throwsA(isA<PlatformException>()));
    expect(phone.calls.last, 'streamDispose');
  });

  for (final (word, end) in [
    ('person', ScreenEnd.person),
    ('screenOff', ScreenEnd.screenOff),
    ('system', ScreenEnd.system),
  ]) {
    test('says that it ended: $word', () async {
      final phone = _Phone();
      final screen = await PhoneScreen.open();
      await phone.end('track', word);
      expect(await screen!.ended, end);
    });
  }

  test('knows of an end that came while it was starting', () async {
    final phone = _Phone();
    final opening = PhoneScreen.open();
    await pumpEventQueue(times: 2);
    await phone.end('track', 'system');
    expect(await (await opening)!.ended, ScreenEnd.system);
  });

  test('the end of an earlier one does not end this', () async {
    final phone = _Phone();
    final screen = await PhoneScreen.open();
    var hasEnded = false;
    unawaited(screen!.ended.then((_) => hasEnded = true));
    await phone.end('earlier', 'system');
    await pumpEventQueue();
    expect(hasEnded, isFalse);
  });

  test('stopping tells Android', () async {
    final phone = _Phone();
    final screen = await PhoneScreen.open();
    await screen!.stop();
    expect(phone.calls.last, 'stop');
  });

  test('a phone keeps the microphone only for a call or for viewers', () async {
    PhoneCall.forget();
    final phone = _Phone();
    final service = LiveKitCallService(
      shareSupport: ShareSupport.detect(
        operatingSystem: 'android',
        environment: {},
      ),
    );
    final voice = service.viewerVoice.state;
    service.state.value = const CallState(phase: CallPhase.joining);
    expect(phone.told, isEmpty);
    service.state.value = const CallState(phase: CallPhase.inCall);
    service.state.value = const CallState(phase: CallPhase.reconnecting);
    expect(phone.told, ['OPEN']);
    service.state.value = const CallState(
      phase: CallPhase.inCall,
      isMuted: true,
    );
    // A moderator's muting counts too.
    service.state.value = const CallState(
      phase: CallPhase.inCall,
      maySpeak: false,
    );
    expect(phone.told, ['OPEN', 'MUTED']);
    voice.value = const ViewerVoiceState(isOn: true);
    service.state.value = const CallState();
    expect(phone.told.last, 'VIEWERS');
    voice.value = const ViewerVoiceState();
    expect(phone.told, ['OPEN', 'MUTED', 'VIEWERS', 'NONE']);
  });

  test('a phone goes on with the sound of a stream', () async {
    PhoneCall.forget();
    final phone = _Phone();
    final service = LiveKitCallService(
      shareSupport: ShareSupport.detect(
        operatingSystem: 'android',
        environment: {},
      ),
    );
    void show(WatchPhase phase, {bool isPictureClosed = true}) =>
        service.watching.state.value = WatchState(
          watched: [
            WatchedShare(
              id: 1,
              channelId: 'here',
              userId: 'ben',
              name: 'Ben',
              phase: phase,
              isPictureClosed: isPictureClosed,
            ),
          ],
        );
    show(WatchPhase.watching, isPictureClosed: false);
    expect(phone.listening, isEmpty);
    show(WatchPhase.watching);
    show(WatchPhase.reconnecting);
    expect(phone.listening, [true]);
    show(WatchPhase.ended);
    expect(phone.listening, [true, false]);
  });

  test('only someone who did not end it themselves is told why', () {
    expect(whyScreenEnded(ScreenEnd.person, 'share'), isNull);
    expect(
      whyScreenEnded(ScreenEnd.screenOff, 'share'),
      'Your share ended, because the screen turned off.',
    );
    expect(
      whyScreenEnded(ScreenEnd.system, 'stream'),
      'Your stream ended, because Android stopped it.',
    );
  });
}
