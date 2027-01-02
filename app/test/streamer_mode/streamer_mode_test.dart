import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/streaming.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';

import '../fake_call_service.dart';
import '../fake_settings_store.dart';

CallState _sharing({required bool isMine}) => CallState(
  phase: CallPhase.inCall,
  shares: [CallShare(id: '1', name: 'Ann', isMine: isMine, isEncrypted: true)],
);

void main() {
  late Settings settings;
  late FakeCallService calls;
  late StreamerMode mode;
  late int changes;

  setUp(() {
    settings = Settings(FakeSettingsStore());
    calls = FakeCallService();
    changes = 0;
    mode = StreamerMode(settings, calls, addressOf: () => 'voice.example.org')
      ..addListener(() => changes++);
  });
  tearDown(() => mode.dispose());

  test('is on while this device shares in a call', () {
    expect(mode.isOn, isFalse);
    calls.state.value = _sharing(isMine: false);
    expect(mode.isOn, isFalse);
    calls.state.value = _sharing(isMine: true);
    expect((mode.isOn, mode.hidesDetails, mode.holdsBack), (true, true, true));
    calls.state.value = const CallState(phase: CallPhase.inCall);
    expect(mode.isOn, isFalse);
    expect(changes, 2);
  });

  test('is on for every part of a stream, from before it is live', () {
    for (final phase in StreamPhase.values) {
      calls.streaming.state.value = StreamState(phase: phase);
      expect(mode.isOn, phase != StreamPhase.off, reason: phase.name);
    }
  });

  test('can always or never be on', () {
    StreamerMode.setUse(settings, StreamerModeUse.always);
    expect(mode.isOn, isTrue);
    StreamerMode.setUse(settings, StreamerModeUse.never);
    calls.state.value = _sharing(isMine: true);
    expect(
      (mode.isOn, mode.hidesDetails, mode.holdsBack),
      (false, false, false),
    );
  });

  test('does only what the person wants of it', () {
    StreamerMode.setUse(settings, StreamerModeUse.always);
    StreamerMode.setHiding(settings, isOn: false);
    expect((mode.hidesDetails, mode.holdsBack), (false, true));
    StreamerMode.setHiding(settings, isOn: true);
    StreamerMode.setHolding(settings, isOn: false);
    expect((mode.hidesDetails, mode.holdsBack), (true, false));
  });

  test('tells nobody about changes that do not matter', () {
    calls.state.value = _sharing(isMine: true);
    changes = 0;
    settings.setChoice('volume', 0.5);
    calls.state.value = CallState(
      phase: CallPhase.inCall,
      isMuted: true,
      shares: calls.state.value.shares,
    );
    expect(changes, 0);
  });

  group('in a message', () {
    for (final (text, shown) in [
      ('Join voice.example.org#c0de now', 'Join (invite hidden) now'),
      ('https://voice.example.org/#c0de', '(invite hidden)'),
      ('https://other.example.net:8443#x-_Y1', '(invite hidden)'),
      ('https://other.example.net/invite#c0de', '(invite hidden)'),
      ('null9://other.example.net:8443/invite#c0de', '(invite hidden)'),
      ('https://other.example.net/guest#c0de', '(invite hidden)'),
      ('VOICE.example.org#c0de', '(invite hidden)'),
      ('10.0.0.5:8080#abc', '(invite hidden)'),
      ('http://localhost:8080#abc', '(invite hidden)'),
      ('[2001:db8::1]:8080#abc', '(invite hidden)'),
      ('`voice.example.org#c0de`', '`(invite hidden)`'),
      ('[join](https://voice.example.org#c0de)', '[join]((invite hidden))'),
      ('It runs on voice.example.org.', 'It runs on (address hidden).'),
      ('See https://voice.example.org/about', 'See (address hidden)/about'),
    ]) {
      test('hides $text', () => expect(mode.withoutInvites(text), shown));
    }

    for (final text in [
      'Look in #general, not C#',
      'https://docs.example.com/page.html#part',
      'https://docs.example.com/a/b#part',
      'myvoice.example.org is another one',
      'Fixes #12. Done',
    ]) {
      test('leaves $text', () => expect(mode.withoutInvites(text), text));
    }
  });
}
