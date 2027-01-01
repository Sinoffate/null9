import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/state/call_volumes.dart';
import 'package:null9/state/settings.dart';

import '../fake_call_service.dart';
import '../fake_settings_store.dart';

CallPerson _ben(String device, {double volume = 1}) => CallPerson(
  id: 'ben:$device',
  name: 'Ben',
  isMe: false,
  isMuted: false,
  isEncrypted: true,
  volume: volume,
);

void main() {
  late FakeCallService calls;
  late Settings settings;
  late CallVolumes volumes;

  void show(List<CallPerson> people) =>
      calls.state.value = CallState(phase: CallPhase.inCall, people: people);

  setUp(() {
    calls = FakeCallService();
    settings = Settings(FakeSettingsStore());
    volumes = CallVolumes(calls, settings);
    addTearDown(() => volumes.dispose());
  });

  test('reach both devices of a person, and nobody else', () {
    show([FakeCallService.me, _ben('1'), _ben('2')]);
    volumes.change('ben', 0.4);
    expect(calls.volumes, {'ben:1': 0.4, 'ben:2': 0.4});
  });

  test('come back in a later call, after the app was closed', () {
    volumes
      ..change('ben', 1.5)
      ..keep('ben')
      ..dispose();
    calls = FakeCallService();
    volumes = CallVolumes(calls, settings);
    show([_ben('3')]);
    expect(calls.volumes, {'ben:3': 1.5});
  });

  test('leave people alone who have the right one already', () {
    show([_ben('1')]);
    expect(calls.volumes, isEmpty);
  });

  test('keep nothing about people at the normal volume', () {
    volumes
      ..change('ben', 0.5)
      ..keep('ben')
      ..change('ben', 1)
      ..keep('ben');
    expect(settings.choice<num>('volume.ben'), isNull);
  });

  test('stay in range whatever the settings file says', () {
    settings.setChoice('volume.ben', 900);
    expect(volumes.of('ben'), CallVolumes.loudest);
  });

  test('one volume for everyone scales what each person has', () {
    volumes
      ..change('ben', 1.5)
      ..keep('ben');
    show([_ben('1')]);
    settings.choicesForNow = CallVolumes.forNow(everyone: 0.5);
    expect(calls.volumes, {'ben:1': 0.75});
    expect(volumes.of('ben'), 1.5);
    volumes.change('ben', 1);
    expect(calls.volumes, {'ben:1': 0.5});
    volumes.keep('ben');
    settings.choicesForNow = const {};
    expect(calls.volumes, {'ben:1': 1});
  });

  test('can be others for now, until the person changes one', () {
    volumes
      ..change('ben', 0.5)
      ..keep('ben');
    show([_ben('1')]);
    settings.choicesForNow = CallVolumes.forNow(
      people: {'ben': 1, 'cat': 0.2},
      soundboards: 0.1,
    );
    expect(calls.volumes, {'ben:1': 1});
    expect(calls.soundboardVolume, 0.1);
    volumes
      ..change('ben', 0.7)
      ..keep('ben');
    expect(volumes.of('ben'), 0.7);
    settings.choicesForNow = const {};
    expect((volumes.of('ben'), volumes.of('cat')), (0.7, 1));
    expect(calls.soundboardVolume, 1);
  });

  test('soundboards can be turned down or off, now and in later calls', () {
    expect(settings.soundboardVolume, 1);
    settings.soundboardVolume = 0;
    expect(calls.soundboardVolume, 0);
    volumes.dispose();
    calls = FakeCallService();
    volumes = CallVolumes(calls, settings);
    expect(calls.soundboardVolume, 0);
  });
}
