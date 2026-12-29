// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'package:livekit_client/livekit_client.dart' show Room;
import 'package:livekit_client/src/internal/events.dart';
import 'package:livekit_client/src/proto/livekit_models.pb.dart'
    show DisconnectReason, ParticipantInfo, ParticipantInfo_State;

/// Tells who left the call from who lost their connection. The media server says which it
/// was, but the kit does not pass that on. It is only good for a sound: the server can say
/// anything.
class Leavers {
  /// Everyone who left, or was moved or removed, and is not back. By the identity on the
  /// media server.
  Set<String> get gone => Set.unmodifiable(_gone);
  final _gone = <String>{};

  static const _ways = {
    DisconnectReason.CLIENT_INITIATED,
    DisconnectReason.PARTICIPANT_REMOVED,
  };

  /// Follows [room], whose own events come after this has heard of it.
  void follow(Room room) {
    _gone.clear();
    room.engine.signalClient.events.on<SignalParticipantUpdateEvent>((event) {
      event.participants.forEach(note);
    });
  }

  void note(ParticipantInfo person) {
    if (person.state == ParticipantInfo_State.DISCONNECTED &&
        _ways.contains(person.disconnectReason)) {
      _gone.add(person.identity);
    } else {
      _gone.remove(person.identity);
    }
  }
}
