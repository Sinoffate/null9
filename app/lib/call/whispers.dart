import 'package:flutter/foundation.dart';

/// The people in one voice channel whom one key of the person reaches.
class WhisperTarget {
  /// With [people] null, everyone in that channel's call, also those who join later.
  const WhisperTarget({
    required this.keyId,
    required this.channelId,
    this.people,
  });

  /// The saved whisper that this belongs to. One can have a target in several channels.
  final String keyId;
  final String channelId;
  final Set<String>? people;

  bool includes(String userId) => people?.contains(userId) ?? true;

  /// As the server wants it.
  Object get to => switch (people) {
    null => 'everyone',
    final some => {'people': some.toList()},
  };

  bool reachesTheSameAs(WhisperTarget other) => setEquals(people, other.people);
}

/// Why a whisper does not work, and will not start again by itself.
enum WhisperProblem {
  /// The person may not whisper there.
  notAllowed,

  /// Too many whispers, or too many channels.
  tooMany,

  /// The server passed on something that an honest one would have refused.
  notPrivate,

  /// Someone's device is not the one in the call.
  wrongDevice,

  /// It ended again soon after it was started again.
  keepsEnding,

  /// The media library failed to encrypt it, or the server refused it.
  failed,
}

/// Someone's device in a whisper group, or on its way in.
class WhisperDevice {
  const WhisperDevice(this.identity, this.deviceKey, {required this.isKnown});

  /// `<user id>:<session id>`.
  final String identity;

  /// Its public key, as text.
  final String deviceKey;

  /// It is in our call with this key, or was verified before. Otherwise the app says "not
  /// verified".
  final bool isKnown;

  String get userId => identity.split(':').first;
}

/// Every whisper that this person sends and hears.
@immutable
class CallWhispers {
  const CallWhispers({
    this.heldKey,
    this.isLost = false,
    this.sent = const [],
    this.toMe = const [],
  });

  /// The [WhisperTarget.keyId] that is held down. The normal microphone is closed
  /// meanwhile, also when nobody hears the whisper.
  final String? heldKey;

  /// The app no longer knows whether the key is down. Nobody hears the person until it is
  /// released, or until they turn their microphone on.
  final bool isLost;

  /// One for each target, in the order that they were set.
  final List<WhisperTo> sent;
  final List<WhisperToMe> toMe;

  /// Whether anyone hears a whisper from this person now.
  bool get isHeard => sent.any((whisper) => whisper.isOpen);
}

/// A whisper to the people of one [target].
@immutable
class WhisperTo {
  const WhisperTo({
    required this.target,
    this.isReady = false,
    this.isOpen = false,
    this.isPaused = false,
    this.listeners = const [],
    this.asking = const [],
    this.impostors = const [],
    this.notAvailable = const {},
    this.problem,
    this.code,
  });

  final WhisperTarget target;

  /// Whether the listeners would hear the person at once.
  final bool isReady;

  /// Whether they hear the person now.
  final bool isOpen;

  /// Whether nobody hears it until someone was removed, or until the server has said who
  /// left meanwhile.
  final bool isPaused;

  /// Everyone who has its keys.
  final List<WhisperDevice> listeners;

  /// Devices that may listen once the person says so.
  final List<WhisperDevice> asking;

  /// Devices that claim to be someone in our call, but are not. They stay out.
  final List<WhisperDevice> impostors;

  /// User ids of those chosen by name whom it can't reach.
  final Set<String> notAvailable;
  final WhisperProblem? problem;

  /// Like the call code. Whoever hears this whisper has the same one.
  final String? code;
}

/// A whisper that this person can hear.
@immutable
class WhisperToMe {
  const WhisperToMe({
    required this.speaker,
    required this.isKnown,
    required this.isTalking,
    required this.others,
    required this.code,
  });

  /// `<user id>:<session id>`, from the keys that the sound uses.
  final String speaker;

  /// Otherwise the app says "not verified".
  final bool isKnown;
  final bool isTalking;

  /// Who else in this channel hears it.
  final List<WhisperDevice> others;
  final String code;
}
