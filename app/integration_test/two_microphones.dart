import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:null9/call/call_service.dart';

/// Gives this machine two more microphones, which hear what its own one hears. They
/// disappear after the test.
Future<List<AudioDevice>> addTwoMicrophones() async {
  final original = await _pactl(['get-default-source']);
  const names = ['Null9TestFirst', 'Null9TestSecond'];
  for (final name in names) {
    final module = await _pactl([
      'load-module',
      'module-remap-source',
      'master=$original',
      'source_name=$name',
      'source_properties=device.description=$name',
    ]);
    addTearDown(() => _pactl(['unload-module', module]));
  }
  final devices = await rtc.Helper.enumerateDevices('audioinput');
  return [
    for (final name in names)
      devices
          .where((device) => device.label == name)
          .map((device) => AudioDevice(id: device.deviceId, name: name))
          .single,
  ];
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

Future<String> _pactl(List<String> arguments) async {
  final result = await Process.run('pactl', arguments);
  expect(result.exitCode, 0, reason: '${result.stderr}');
  return (result.stdout as String).trim();
}
