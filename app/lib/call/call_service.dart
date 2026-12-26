import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'call_access.dart';
import 'share_support.dart';

/// Everything the app needs from a call.
///
/// No other part of the app knows which media library is behind it, so that the
/// library can be replaced.
abstract interface class CallService {
  ValueListenable<CallState> get state;

  /// Joins unmuted. Throws a [CallException] if it can't. Leaving in the
  /// meantime cancels it.
  ///
  /// Push to talk and voice activation start with [microphoneOpen] false, so
  /// that nobody is heard before they mean to. See [setMicrophoneOpen].
  ///
  /// With [isMuted] the person joins muted, and stays so until they unmute.
  /// Someone who may not speak always does, and their microphone stays off.
  Future<void> join(
    CallAccess access, {
    bool microphoneOpen = true,
    bool isMuted = false,
  });
  Future<void> leave();

  /// Muting shows to everyone in the call. Only the person's own choice may
  /// unmute: never call it by itself, such as when a moderator ends a mute.
  Future<void> setMuted(bool muted);

  /// Stops all sound from the call and mutes too. Undoing it brings back the
  /// mute setting from before.
  Future<void> setDeafened(bool deafened);

  /// Opens or closes the microphone for push to talk and voice activation.
  ///
  /// Nobody sees this as muting. It never opens a muted microphone.
  Future<void> setMicrophoneOpen(bool open);

  /// How loud the microphone is, from 0 to 1, about every 20 ms during a call.
  /// It keeps going while the microphone is closed or muted, and stays on this
  /// device.
  Stream<double> get microphoneLevel;

  /// Changes how loud one person is, for this device only. 1 is normal.
  Future<void> setVolume(CallPerson person, double volume);

  /// The microphones to choose from. Empty where the system chooses.
  Future<List<AudioDevice>> microphones();
  Future<List<AudioDevice>> speakers();
  Future<void> useMicrophone(AudioDevice device);
  Future<void> useSpeaker(AudioDevice device);

  ShareSupport get shareSupport;

  /// The screens and windows to choose from. On some desktops this makes the
  /// system ask the person for permission.
  Future<List<ShareSource>> shareSources();
  Future<void> startShare(ShareSource source, {required int frameRate});
  Future<void> stopShare();

  /// Sets the server's limits, for this share and later ones.
  Future<void> limitShare(ShareLimits limits);

  /// The picture of a [CallShare].
  Widget pictureOf(CallShare share);
}

/// Something went wrong in a call. [message] is for the user.
class CallException implements Exception {
  const CallException(this.message);

  final String message;

  @override
  String toString() => message;
}

enum CallPhase { idle, joining, inCall, reconnecting }

@immutable
class CallState {
  const CallState({
    this.phase = CallPhase.idle,
    this.isMuted = false,
    this.isDeafened = false,
    this.isMicrophoneOpen = false,
    this.maySpeak = true,
    this.delay,
    this.people = const [],
    this.shares = const [],
    this.notice,
  });

  final CallPhase phase;
  final bool isMuted;
  final bool isDeafened;

  /// Whether others hear what this device's microphone picks up now.
  final bool isMicrophoneOpen;

  /// Whether the media server takes sound from this person. When it stops, they
  /// are muted, and they stay muted once it is allowed again.
  final bool maySpeak;

  /// How long a packet takes to reach the server and come back, once known.
  final Duration? delay;
  final List<CallPerson> people;
  final List<CallShare> shares;

  /// Why the call ended, when the person did not end it.
  final String? notice;
}

@immutable
class CallPerson {
  const CallPerson({
    required this.id,
    required this.name,
    required this.isMe,
    required this.isMuted,
    required this.isEncrypted,
    this.isTalking = false,
    this.isOnlyListening = false,
    this.volume = 1,
  });

  /// `<user id>:<session id>`, because someone can join from two devices.
  final String id;
  final String name;
  final bool isMe;
  final bool isMuted;

  String get userId => id.split(':').first;

  /// The media server works this out from loudness, without hearing anything.
  final bool isTalking;

  /// Whether they send nothing and may not speak, so there is nothing to check
  /// the encryption of.
  final bool isOnlyListening;

  /// How loud they are on this device. 1 is normal.
  final double volume;

  /// Whether this app has seen encryption work on everything they send.
  final bool isEncrypted;
}

@immutable
class CallShare {
  const CallShare({
    required this.id,
    required this.name,
    required this.isMine,
    required this.isEncrypted,
  });

  final String id;

  /// Who is sharing.
  final String name;
  final bool isMine;
  final bool isEncrypted;
}

@immutable
class AudioDevice {
  const AudioDevice({required this.id, required this.name});

  final String id;
  final String name;
}

enum ShareKind { screen, window }

@immutable
class ShareSource {
  const ShareSource({required this.id, required this.name, required this.kind});

  final String id;
  final String name;
  final ShareKind kind;
}
