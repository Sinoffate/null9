import 'package:livekit_client/livekit_client.dart';

/// For someone who joins with the bare kit. Next to a call of the app they have to ask for
/// every address themselves, see `anyAddress` in `lib/call/steady_recording.dart`.
const plainConnection = ConnectOptions(
  rtcConfiguration: RTCConfiguration(
    iceTransportPolicy: RTCIceTransportPolicy.all,
  ),
);
