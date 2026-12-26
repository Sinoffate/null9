// The kit has no public way to give a room these parts.
// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'package:livekit_client/livekit_client.dart';
import 'package:livekit_client/src/core/engine.dart';

import 'constant_bitrate.dart';
import 'incoming_tracks.dart';

/// Makes a room that sends voice at a constant bitrate, and in which everything
/// received stays silent until [IncomingTrack.isOpen] says otherwise.
///
/// Connect it with [callConnection].
Room callRoom(RoomOptions options, CallConnections connections) => Room(
  roomOptions: options,
  engine: Engine(
    connectOptions: callConnection,
    roomOptions: options,
    signalClient: ConstantBitrateSignals(),
    peerConnectionCreate: connections.connect,
  ),
);

const callConnection = ConnectOptions(
  autoSubscribe: false,
  // With one connection for both directions, sound starts before we hear of it.
  // With two, the server offers what it sends, and it starts once we answer.
  singlePeerConnection: false,
);
