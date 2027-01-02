import 'call_service.dart';

/// How far the app is with checking that a call is encrypted. All of it happens by itself.
enum EncryptionStep {
  /// Setting up keys and the connection. Nothing is sent or played.
  joining,

  /// The keys or the connection are lost, and the app is getting them back.
  reconnecting,

  /// Something was not seen to be encrypted yet, so it stays closed.
  checking,

  /// Something stays closed for longer than a check takes.
  failing,

  /// Everyone typed the same test key.
  testKey,

  /// No sound came yet from someone who is not muted. That is no problem with the
  /// encryption, but nothing proves it either.
  waiting,

  /// Nobody sends anything that could be checked.
  ready,
  encrypted,
}

/// Something that stays closed because it did not pass the check.
typedef Blocked = ({String id, String name, bool isMine, bool isShare});

/// What the person needs to know about the encryption of their call.
class EncryptionStatus {
  const EncryptionStatus._(this.step, [this.blocked = const []]);

  factory EncryptionStatus.of(CallState state) {
    if (state.notPrivate == NotPrivate.typedKey) {
      return const EncryptionStatus._(EncryptionStep.testKey);
    }
    switch (state.phase) {
      case CallPhase.idle || CallPhase.joining:
        return const EncryptionStatus._(EncryptionStep.joining);
      case CallPhase.reconnecting:
        return const EncryptionStatus._(EncryptionStep.reconnecting);
      case CallPhase.inCall:
        if (!state.isPrivate || state.people.isEmpty) {
          return const EncryptionStatus._(EncryptionStep.checking);
        }
    }
    // The media server fills a muted person's sound with silence that nobody can decrypt.
    // The call keeps that closed, whatever the server says about them.
    // While the call goes over to another network, our own sound waits for a moment.
    final heard = state.people.where(
      (person) => !person.isMuted && !(state.isMoving && person.isMe),
    );
    final blocked = [
      for (final person in heard)
        if (state.overdue.contains(person.id))
          (
            id: person.id,
            name: person.name,
            isMine: person.isMe,
            isShare: false,
          ),
      for (final share in state.shares)
        if (state.overdue.contains(share.id))
          (id: share.id, name: share.name, isMine: share.isMine, isShare: true),
    ];
    if (blocked.isNotEmpty) {
      return EncryptionStatus._(EncryptionStep.failing, blocked);
    }
    if (!heard.every((person) => person.isEncrypted || person.isSilent) ||
        !state.shares.every(
          (share) => share.isEncrypted || state.isMoving && share.isMine,
        )) {
      return const EncryptionStatus._(EncryptionStep.checking);
    }
    if (!heard.every((person) => person.isEncrypted)) {
      return const EncryptionStatus._(EncryptionStep.waiting);
    }
    return EncryptionStatus._(
      heard.isEmpty && state.shares.isEmpty
          ? EncryptionStep.ready
          : EncryptionStep.encrypted,
    );
  }

  final EncryptionStep step;

  /// Everything that did not pass the check. Empty unless [step] is
  /// [EncryptionStep.failing].
  final List<Blocked> blocked;

  /// The step in a few words, as the sign in the call says it.
  String get words => switch (step) {
    EncryptionStep.joining || EncryptionStep.checking => 'Checking encryption',
    EncryptionStep.reconnecting => 'Reconnecting',
    EncryptionStep.failing => 'Problem with ${_blockedWords()}',
    EncryptionStep.testKey => 'Test key',
    EncryptionStep.waiting => 'Waiting for sound',
    EncryptionStep.ready => 'Ready to encrypt',
    EncryptionStep.encrypted => 'Encrypted',
  };

  String _blockedWords() {
    final people = {for (final one in blocked) (one.name, one.isMine)}.length;
    if (people > 1) return '$people people';
    final (id: _, :name, :isMine, :isShare) = blocked.first;
    return '${isMine ? 'your' : "$name's"} ${isShare ? 'screen' : 'sound'}';
  }
}
