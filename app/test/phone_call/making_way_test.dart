import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/streaming.dart';
import 'package:null9/call/viewer_voice.dart';
import 'package:null9/phone_call/making_way.dart';
import 'package:null9/state/settings.dart';

import '../fake_call_service.dart';
import '../fake_settings_store.dart';
import 'fake_phone.dart';

void main() {
  late FakeCallService calls;
  late FakePhone phone;
  late Settings settings;
  late MakingWay way;
  late int signs;

  setUp(() {
    calls = FakeCallService();
    phone = FakePhone();
    settings = Settings(FakeSettingsStore())
      ..isTestVersion = true
      ..triesLater = true;
    signs = 0;
    way = MakingWay(
      calls: calls,
      system: phone,
      settings: settings,
      signOpen: () async => signs++,
    );
  });
  tearDown(() => way.dispose());

  void join() => calls.state.value = const CallState(phase: CallPhase.inCall);

  test('it looks at the phone only during a call', () {
    expect(phone.asked, isEmpty);
    calls.state.value = const CallState(phase: CallPhase.joining);
    join();
    expect(phone.asked, ['start']);
    calls.state.value = const CallState();
    expect(phone.asked, ['start', 'stop']);
  });

  test('a phone call takes the call, and gives back only the sound', () async {
    join();
    phone.ring();
    expect(calls.state.value.phone.isBusy, isTrue);
    phone.hangUp();
    await pumpEventQueue();
    expect(calls.phoneLog, ['make way', 'end way']);
    expect(calls.state.value.isMuted, isTrue);
    expect(calls.state.value.isDeafened, isFalse);
    expect(signs, 0);
  });

  test('the sound for an open microphone plays if they chose that', () async {
    way.unmutes = true;
    join();
    phone
      ..ring()
      ..hangUp();
    await pumpEventQueue();
    expect(signs, 1);
  });

  test('a call that begins while the phone is in use makes way too', () {
    join();
    phone.ring();
    // They move to another call.
    calls.state.value = const CallState(phase: CallPhase.joining);
    expect(calls.phoneLog, ['make way', 'make way']);
    expect(calls.state.value.isMuted, isTrue);
  });

  test('a stream and what viewers hear make way outside a call', () {
    calls.streaming.state.value = const StreamState(
      phase: StreamPhase.live,
      channelId: 'c1',
    );
    calls.viewerVoice.state.value = const ViewerVoiceState(isOn: true);
    expect(phone.asked, ['start']);
    phone.ring();
    expect(calls.streaming.state.value.isHeld, isTrue);
    expect(calls.viewerVoice.state.value.isOn, isFalse);
    phone.hangUp();
    expect(calls.streaming.state.value.isHeld, isTrue);
  });

  test('turning it off ends it, and opens nothing', () async {
    way.unmutes = true;
    join();
    phone.ring();
    way.isOn = false;
    await pumpEventQueue();
    expect(calls.phoneLog, ['make way', 'end way']);
    expect(phone.asked, ['start', 'stop']);
    expect(signs, 0);
    expect(calls.state.value.isMuted, isTrue);
    phone.ring();
    expect(calls.phoneLog, hasLength(2));
  });

  test('it is not there without what comes later', () {
    settings.triesLater = false;
    join();
    expect(phone.asked, isEmpty);
  });
}
