// The kit has no public way to give a room these parts.
// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart';
import 'package:livekit_client/src/core/engine.dart';

import 'constant_bitrate.dart';
import 'incoming_tracks.dart';

/// Makes a room that sends voice at a constant bitrate, and in which everything
/// received stays silent until [IncomingTrack.isOpen] says otherwise.
///
/// Voice is sent as music while [isForMusic] says so. A change counts from the next time
/// that both sides agree on what is sent. See [agreeAgain].
///
/// Connect it with [callConnection].
Room callRoom(
  RoomOptions options,
  CallConnections connections, {
  bool Function()? isForMusic,
}) {
  final engine = Engine(
    connectOptions: callConnection,
    roomOptions: options,
    signalClient: ConstantBitrateSignals(isForMusic: isForMusic),
    peerConnectionCreate: connections.connect,
  );
  // After a network cut the kit holds back the server's new addresses, sometimes until
  // long after it should. Then nothing is heard for 10 seconds. They always come after the
  // offer they belong to, so nothing needs holding back. LiveKit has fixed this, but
  // not yet in a release. Remove this once kit 2.16.0 is replaced by one with the fix.
  connections.beforeAddress = () => engine.subscriber?.restartingIce = false;
  return Room(roomOptions: options, engine: engine);
}

/// Has both sides agree again on how to send what is being sent. Nothing is taken off the
/// connection for it, so its encryption stays in place.
Future<void> agreeAgain(Room room) => room.engine.negotiate();

/// Whether the connection of [room] was ended for good, by us or by the server.
bool hasEnded(Room room) => room.engine.isClosed;

const callConnection = ConnectOptions(
  autoSubscribe: false,
  // With one connection for both directions, sound starts before we hear of it.
  // With two, the server offers what it sends, and it starts once we answer.
  singlePeerConnection: false,
);

/// What the media library says about everything a call sends and receives. Asking for a
/// whole connection at once costs far less than asking for each track.
Future<List<rtc.StatsReport>> reportsOf(Room room) async {
  final reports = await Future.wait([
    for (final way in [room.engine.publisher, room.engine.subscriber])
      if (way != null) way.pc.getStats(),
  ]);
  return reports.expand((some) => some).toList();
}
