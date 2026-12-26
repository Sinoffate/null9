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

  /// Joins with the microphone on. Throws a [CallException] if it can't.
  Future<void> join(CallAccess access);
  Future<void> leave();
  Future<void> setMuted(bool muted);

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
    this.people = const [],
    this.shares = const [],
    this.notice,
  });

  final CallPhase phase;
  final bool isMuted;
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
  });

  final String id;
  final String name;
  final bool isMe;
  final bool isMuted;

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
