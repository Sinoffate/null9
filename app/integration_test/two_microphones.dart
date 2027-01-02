import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:null9/call/call_service.dart';

const _names = ['Null9TestFirst', 'Null9TestSecond'];

/// Gives this machine two more microphones, which hear what its own one hears. They
/// disappear after the test.
Future<List<AudioDevice>> addTwoMicrophones() async {
  for (final name in _names) {
    await plugIn(name);
  }
  final devices = await rtc.Helper.enumerateDevices('audioinput');
  return [
    for (final name in _names)
      devices
          .where((device) => device.label == name)
          .map((device) => AudioDevice(id: device.deviceId, name: name))
          .single,
  ];
}

/// Adds a microphone that hears what the machine's own one hears. The answer unplugs it,
/// and so does the end of the test.
Future<Future<void> Function()> plugIn(String name) async {
  final original = await _pactl(['get-default-source']);
  final module = await _pactl([
    'load-module',
    'module-remap-source',
    'master=$original',
    'source_name=$name',
    'source_properties=device.description=$name',
  ]);
  var isIn = true;
  Future<void> unplug() async {
    if (!isIn) return;
    isIn = false;
    await _pactl(['unload-module', module]);
  }

  addTearDown(unplug);
  return unplug;
}

/// Adds a microphone that hears only what is played on the speaker `<name>Room`, until the
/// test ends.
Future<void> addMicrophoneInRoom(String name) async {
  await addSpeaker('${name}Room');
  final module = await _pactl([
    'load-module',
    'module-remap-source',
    'master=${name}Room.monitor',
    'source_name=$name',
    'source_properties=device.description=$name',
  ]);
  addTearDown(() => _pactl(['unload-module', module]));
}

/// Makes this the speaker that the system chooses, until the test ends.
Future<void> chooseSpeaker(String name) async {
  final before = await _pactl(['get-default-sink']);
  addTearDown(() => _pactl(['set-default-sink', before]));
  await _pactl(['set-default-sink', name]);
}

/// Adds a speaker that no microphone hears, until the test ends.
Future<void> addSpeaker(String name, {int channels = 2}) async {
  final module = await _pactl([
    'load-module',
    'module-null-sink',
    'sink_name=$name',
    'channels=$channels',
  ]);
  addTearDown(() => _pactl(['unload-module', module]));
}

/// Makes this the microphone that the system chooses, until the test ends.
Future<void> chooseForSystem(String name) async {
  final before = await _pactl(['get-default-source']);
  addTearDown(() => _pactl(['set-default-source', before]));
  await _pactl(['set-default-source', name]);
}

/// The names of the microphones that programs record from now, as the sound server has
/// them.
Future<Set<String>> microphonesInUse() async {
  final names = {
    for (final [index, name, ...] in await _list('sources')) index: name,
  };
  return {
    for (final [_, source, ...] in await _list('source-outputs'))
      ?names[source],
  }..removeWhere((name) => !name.startsWith('Null9Test'));
}

Future<List<List<String>>> _list(String what) async => [
  for (final line in (await _pactl(['list', 'short', what])).split('\n'))
    if (line.isNotEmpty) line.split('\t'),
];

/// Stops the default microphone or speaker while [during] runs, as a device that stalls.
Future<void> withStalled(String kind, Future<void> Function() during) async {
  final device = await _pactl(['get-default-$kind']);
  await _pactl(['suspend-$kind', device, '1']);
  try {
    await during();
  } finally {
    await _pactl(['suspend-$kind', device, '0']);
  }
}

Future<String> _pactl(List<String> arguments) async {
  final result = await Process.run('pactl', arguments);
  expect(result.exitCode, 0, reason: '${result.stderr}');
  return (result.stdout as String).trim();
}
