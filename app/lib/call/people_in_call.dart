import 'call_service.dart';
import 'share_connection.dart';

/// What someone sends.
typedef SentTrack = ({
  String owner,
  bool isAudio,
  bool isSoundboard,
  bool isLine,
  bool isOpen,
  bool isTalking,
  bool isSilent,
});

/// Someone on the media server, and what that server says about them. It can say anything,
/// so [identity] and [name] only count for someone who sends nothing.
class Sender {
  const Sender({
    required this.identity,
    required this.name,
    required this.isMe,
    required this.isMuted,
    required this.tracks,
  });

  final String identity;
  final String name;
  final bool isMe;
  final bool isMuted;

  /// Everything they send. The owner is the person whose keys it is decrypted with. This
  /// app works out the rest too.
  final List<SentTrack> tracks;

  Sender _onlySound() => Sender(
    identity: identity,
    name: name,
    isMe: isMe,
    isMuted: isMuted,
    tracks: [...tracks.where((track) => track.isAudio)],
  );
}

/// Everyone in the call: who is on the media server, and who only has the keys.
///
/// Sound belongs to the person whose keys it uses, because only they can have sent it.
/// [nameOf] gives someone's name on the Null9 server. It is null in a test call, which has
/// no such server. [deviceKeys] has the public key of each device in the keys.
///
/// A connection that only sends what a device shares, or only receives shares, is not
/// someone in the call. A picture says nothing about the people either, because it has keys
/// of its own. Only a test call has none for it.
List<CallPerson> peopleInCall({
  required String me,
  required Iterable<Sender> senders,
  required Iterable<String> withKeys,
  required Map<String, String> deviceKeys,
  required String Function(String userId)? nameOf,
  required Map<String, double> volumes,
  required bool isMuted,
}) {
  final sentBy = <String, List<Sender>>{};
  for (var sender in senders) {
    if (nameOf != null) sender = sender._onlySound();
    final owners = {
      if (sender.isMe) me else for (final track in sender.tracks) track.owner,
    };
    for (final id in owners.isEmpty ? {sender.identity} : owners) {
      if (isShareConnection(id) || isWatchConnection(id)) continue;
      (sentBy[id] ??= []).add(sender);
    }
  }
  return [
    // Whoever has the keys can listen, whatever the media server says.
    for (final id in {...sentBy.keys, ...withKeys})
      _describe(
        id,
        sentBy[id] ?? const [],
        isMe: id == me,
        name: nameOf?.call(id.split(':').first),
        isMuted: id == me ? isMuted : null,
        volume: volumes[id] ?? 1,
        deviceKey: deviceKeys[id],
      ),
  ];
}

CallPerson _describe(
  String id,
  List<Sender> senders, {
  required bool isMe,
  required String? name,
  required bool? isMuted,
  required double volume,
  required String? deviceKey,
}) {
  bool isTheirs(SentTrack track) => isMe || track.owner == id;
  final tracks = [
    for (final sender in senders) ...sender.tracks.where(isTheirs),
  ];
  // A soundboard sends nothing between sounds, so there may be nothing to check for long. It
  // is not played before that.
  final checked = tracks.where((track) => !track.isSoundboard);
  bool isHeard({required bool onSoundboard}) => tracks.any(
    (track) =>
        track.isAudio &&
        track.isSoundboard == onSoundboard &&
        track.isOpen &&
        track.isTalking,
  );
  final isPlayingSound = isHeard(onSoundboard: true);
  final given = senders.firstOrNull?.name ?? '';
  return CallPerson(
    id: id,
    name: name ?? (given.isEmpty ? id : given),
    isMe: isMe,
    isMuted: isMuted ?? senders.every((sender) => sender.isMuted),
    isEncrypted: checked.isNotEmpty && checked.every((track) => track.isOpen),
    isConnected: senders.isNotEmpty,
    isTalking: isHeard(onSoundboard: false),
    isPlayingSound: isPlayingSound,
    isReadingOut:
        isPlayingSound &&
        tracks.any(
          (track) => track.isSoundboard && track.isLine && track.isTalking,
        ),
    isSilent:
        checked.any((track) => track.isAudio) &&
        // Others only send while they talk. That says nothing once they were checked.
        checked.every(
          (track) => track.isAudio
              ? track.isSilent && (isMe || !track.isOpen)
              : track.isOpen,
        ),
    volume: volume,
    deviceKey: deviceKey,
  );
}
