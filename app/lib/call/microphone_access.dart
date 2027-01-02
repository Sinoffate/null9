import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'call_service.dart';
import 'windows_microphone.dart';

/// Whether the system lets Null9 use a microphone.
abstract interface class MicrophoneAccess {
  factory MicrophoneAccess.ofThisSystem(
    Future<List<AudioDevice>> Function() microphones,
  ) => switch (Platform.operatingSystem) {
    'android' => const AndroidMicrophoneAccess(),
    'windows' => const WindowsMicrophoneAccess(),
    _ => ListedMicrophoneAccess(microphones),
  };

  /// Says what is wrong, or null if nothing is. Lets the system ask the person first,
  /// where it does that.
  Future<MicrophoneProblem?> ask();

  /// The same as [ask], but never asks the person.
  Future<MicrophoneProblem?> look();

  /// Opens the page of the system where the person can allow the microphone. Answers
  /// whether that worked.
  Future<bool> openSettings();
}

/// A TV. While [onlyListens] says so, nobody is asked for a microphone and none is opened.
class TvMicrophoneAccess implements MicrophoneAccess {
  const TvMicrophoneAccess({
    required this.onlyListens,
    this.usual = const AndroidMicrophoneAccess(),
  });

  final bool Function() onlyListens;
  final MicrophoneAccess usual;

  @override
  Future<MicrophoneProblem?> ask() async =>
      onlyListens() ? MicrophoneProblem.listens : await usual.ask();

  @override
  Future<MicrophoneProblem?> look() async =>
      onlyListens() ? MicrophoneProblem.listens : await usual.look();

  @override
  Future<bool> openSettings() => usual.openSettings();
}

class AndroidMicrophoneAccess implements MicrophoneAccess {
  const AndroidMicrophoneAccess();

  static const _channel = MethodChannel('null9/microphone');

  @override
  Future<MicrophoneProblem?> ask() => _problem('ask');

  @override
  Future<MicrophoneProblem?> look() => _problem('look');

  Future<MicrophoneProblem?> _problem(String method) async =>
      switch (await _channel.invokeMethod<String>(method)) {
        'refused' => MicrophoneProblem.refused,
        'blocked' => MicrophoneProblem.blocked,
        'missing' => MicrophoneProblem.missing,
        _ => null,
      };

  @override
  Future<bool> openSettings() async =>
      await _channel.invokeMethod<bool>('openSettings') ?? false;
}

/// Windows never asks about apps like this one. The person changes it in the settings.
class WindowsMicrophoneAccess implements MicrophoneAccess {
  const WindowsMicrophoneAccess();

  @override
  Future<MicrophoneProblem?> ask() => look();

  /// Opening a device can take a moment, so this must not hold up the screen.
  @override
  Future<MicrophoneProblem?> look() => Isolate.run(findWindowsProblem);

  @override
  Future<bool> openSettings() =>
      launchUrl(Uri.parse('ms-settings:privacy-microphone'));
}

/// Linux lets every app like this one record, so only a microphone can be missing.
class ListedMicrophoneAccess implements MicrophoneAccess {
  const ListedMicrophoneAccess(this.microphones);

  final Future<List<AudioDevice>> Function() microphones;

  @override
  Future<MicrophoneProblem?> ask() => look();

  @override
  Future<MicrophoneProblem?> look() async =>
      (await microphones()).isEmpty ? MicrophoneProblem.missing : null;

  @override
  Future<bool> openSettings() async => false;
}
