import 'package:livekit_client/livekit_client.dart';

import '../call/call_details.dart';
import '../call/call_service.dart';
import '../call/share_part.dart' show ShareEnd;
import '../call/share_support.dart';
import '../updates/updater.dart' show UpdatePhase;
import 'log_entry.dart';

/// How the call is now. It leaves out which call, and who is in it.
class CallEntry extends LogEntry {
  CallEntry(CallState state, {required this.after})
    : phase = state.phase,
      people = state.people.length,
      isPrivate = state.isPrivate,
      trouble = state.trouble,
      endedByItself = state.phase == CallPhase.idle && state.notice != null,
      wasTakenOut = state.wasTakenOut;

  final CallPhase phase;

  /// How long it was in the phase before.
  final Duration after;
  final int people;
  final bool isPrivate;
  final CallTrouble? trouble;
  final bool endedByItself;
  final bool wasTakenOut;

  @override
  String get kind => 'call';

  @override
  Map<String, Object?> get values => {
    'phase': phase,
    'after': after,
    if (phase != CallPhase.idle) ...{'people': people, 'private': isPrivate},
    'trouble': trouble,
    'ended_by_itself': endedByItself ? true : null,
    'taken_out': wasTakenOut ? true : null,
  };
}

/// The keys of the call were agreed on, or no longer are.
class CallPrivacyEntry extends LogEntry {
  const CallPrivacyEntry(this.notPrivate);
  final NotPrivate? notPrivate;

  @override
  String get kind => 'call encryption';

  @override
  Map<String, Object?> get values => {
    'private': notPrivate == null,
    'why_not': notPrivate,
  };
}

/// Why connecting to the media server failed. The error's text can hold the token.
class CallRefused extends LogEntry {
  const CallRefused(this.error);
  final Object error;

  @override
  String get kind => 'call refused';

  @override
  Map<String, Object?> get values => {
    'type': SafeText.typeOf(error),
    if (error case ConnectException(:final reason, :final statusCode)) ...{
      'reason': reason,
      'status': statusCode,
    },
  };
}

/// The media server or the network ended the call.
class CallDisconnected extends LogEntry {
  const CallDisconnected(this.reason);
  final DisconnectReason? reason;

  @override
  String get kind => 'call disconnected';

  @override
  Map<String, Object?> get values => {'reason': reason};
}

/// The connection of the call got bad, or good again.
class CallQualityEntry extends LogEntry {
  const CallQualityEntry(this.numbers);
  final CallDetails numbers;

  static int? _percent(double? part) =>
      part == null ? null : (part * 100).round();

  @override
  String get kind => 'call quality';

  @override
  Map<String, Object?> get values => {
    'problem': numbers.problem,
    'ping': numbers.ping,
    'lost_received_percent': _percent(numbers.received.lost),
    'lost_sent_percent': _percent(numbers.sent.lost),
    'jitter_received': numbers.received.jitter,
    'jitter_sent': numbers.sent.jitter,
  };
}

class MicrophoneEntry extends LogEntry {
  const MicrophoneEntry(this.problem);

  /// Null once it works again.
  final MicrophoneProblem? problem;

  @override
  String get kind => 'microphone';

  @override
  Map<String, Object?> get values => {
    'works': problem == null,
    'problem': problem,
  };
}

/// This device started or stopped to share. It leaves out what.
class ShareEntry extends LogEntry {
  const ShareEntry({
    required this.isSharing,
    this.encoder,
    this.format,
    this.hasSound = false,
    this.endedByItself = false,
  });

  final bool isSharing;
  final ShareEncoder? encoder;

  /// Null unless the person chose a newer format than H.264.
  final FormatInUse? format;
  final bool hasSound;
  final bool endedByItself;

  @override
  String get kind => 'share';

  @override
  Map<String, Object?> get values => {
    'on': isSharing,
    'encoder': encoder,
    'format': format?.now,
    'wanted': format?.wish,
    'for_viewers': (format?.isForViewers ?? false) ? true : null,
    'sound': isSharing ? hasSound : null,
    'ended_by_itself': endedByItself ? true : null,
  };
}

/// The picture of someone else arrives, but nothing of it is decoded.
class PictureStalled extends LogEntry {
  const PictureStalled(
    this.counts, {
    required this.format,
    required this.hasPlayed,
    required this.isGivenUp,
  });

  /// What the media library says about what arrived. Only numbers are written down.
  final Map<Object?, Object?> counts;

  /// Null for what every app can play.
  final ShareFormat? format;
  final bool hasPlayed;

  /// Whether the app asks for H.264 now, if it was a newer format.
  final bool isGivenUp;

  @override
  String get kind => 'picture stalled';

  @override
  Map<String, Object?> get values => {
    'format': format,
    'played': hasPlayed,
    'given_up': isGivenUp,
    for (final name in const [
      'packetsReceived',
      'packetsLost',
      'framesReceived',
      'framesDecoded',
      'framesDropped',
      'keyFramesDecoded',
      'pliCount',
    ])
      if (counts[name] case final num count) name: count,
  };
}

/// The separate program that shares has ended.
class SharePartEnded extends LogEntry {
  const SharePartEnded(this.why);
  final ShareEnd why;

  @override
  String get kind => 'share program ended';

  @override
  Map<String, Object?> get values => {'why': why};
}

class UpdateEntry extends LogEntry {
  const UpdateEntry(this.phase, {required this.hasFailed});
  final UpdatePhase phase;
  final bool hasFailed;

  @override
  String get kind => 'update';

  @override
  Map<String, Object?> get values => {
    'phase': phase,
    'failed': hasFailed ? true : null,
  };
}
