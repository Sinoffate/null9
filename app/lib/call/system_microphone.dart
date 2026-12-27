import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;

import 'call_service.dart';
import 'windows_microphone.dart';

/// Knows which microphone "the system's choice" is. The media library doesn't: left alone,
/// it opens the first one it lists on Windows, whatever the person set there.
class SystemMicrophone {
  const SystemMicrophone({
    required this.find,
    this.mustBeChosen = false,
    this.canMove = false,
  });

  factory SystemMicrophone.ofThisSystem() => switch (Platform.operatingSystem) {
    'windows' => const SystemMicrophone(
      find: _findOnWindows,
      mustBeChosen: true,
    ),
    'android' => const SystemMicrophone(find: findOnAndroid, canMove: true),
    // The library lists it first, and opens it.
    _ => const SystemMicrophone(find: _findNothing),
  };

  /// The system's own microphone, or null if it does not say. The name can be empty when
  /// the library lists the same device.
  final Future<AudioDevice?> Function() find;

  /// Whether a call only uses it when told to.
  final bool mustBeChosen;

  /// Whether the system goes on with another one by itself, as a phone does when a headset
  /// comes or goes.
  final bool canMove;

  /// All microphones, with the system's own one first.
  Future<List<AudioDevice>> list() async {
    final devices = [
      for (final device in await rtc.Helper.enumerateDevices('audioinput'))
        AudioDevice(id: device.deviceId, name: device.label),
    ];
    AudioDevice? own;
    try {
      own = await find();
    } catch (_) {
      // The list is still of use.
    }
    return own == null ? devices : putFirst(own, devices);
  }

  /// The device to open where nobody chose one, or null to leave that to the library.
  Future<AudioDevice?> toOpen() async =>
      mustBeChosen ? (await list()).firstOrNull : null;
}

/// The library leaves some out, such as USB headsets on Android.
List<AudioDevice> putFirst(AudioDevice own, List<AudioDevice> devices) {
  final listed = devices.where((device) => device.id == own.id).firstOrNull;
  if (listed == null && own.name.isEmpty) return devices;
  return [
    listed ?? own,
    for (final device in devices)
      if (device.id != own.id) device,
  ];
}

Future<AudioDevice?> _findNothing() async => null;

Future<AudioDevice?> _findOnWindows() async {
  final id = await Isolate.run(findWindowsDefault);
  return id == null ? null : AudioDevice(id: id, name: '');
}

/// Only known while Null9 records.
Future<AudioDevice?> findOnAndroid() async {
  final found = await const MethodChannel('null9/microphone')
      .invokeMapMethod<String, String>('inUse');
  return switch (found) {
    {'id': final id, 'name': final name} => AudioDevice(id: id, name: name),
    _ => null,
  };
}
