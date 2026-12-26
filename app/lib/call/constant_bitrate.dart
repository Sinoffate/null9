// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'package:livekit_client/livekit_client.dart';
import 'package:livekit_client/src/core/engine.dart';
import 'package:livekit_client/src/core/signal_client.dart';
import 'package:livekit_client/src/internal/events.dart';
import 'package:livekit_client/src/support/websocket.dart';

/// Makes a room whose voice packets all have the same size while someone talks, so that
/// their sizes say nothing about the words. See `docs/voice-settings.md`.
///
/// The Opus encoder does this when the other side asks for it, and LiveKit's server never
/// asks, so this adds it to each of the server's answers.
Room roomWithConstantBitrate(RoomOptions options) => Room(
  roomOptions: options,
  engine: Engine(
    connectOptions: const ConnectOptions(),
    roomOptions: options,
    signalClient: _Signals(),
  ),
);

class _Signals extends SignalClient {
  _Signals() : super(LiveKitWebSocket.connect);

  final _edited = _EditedSignals();

  @override
  EventsEmitter<SignalEvent> get events => _edited;
}

/// Edits each answer before anything in the kit sees it.
class _EditedSignals extends EventsEmitter<SignalEvent> {
  @override
  void emit(SignalEvent event) {
    if (event is SignalAnswerEvent) {
      event.sd.sdp = withConstantBitrate(event.sd.sdp ?? '');
    }
    super.emit(event);
  }
}

/// Asks for a constant bitrate wherever [sdp], which describes a connection, uses Opus.
///
/// A dishonest server may write it so that the media library reads it differently from
/// us. So this first removes all it says on the subject, whichever codec that is for.
String withConstantBitrate(String sdp) {
  final edited = StringBuffer();
  for (final line in sdp.split(RegExp('[\r\n]+'))) {
    if (line.isEmpty) continue;
    final settings = _settings.firstMatch(line);
    if (settings == null) {
      edited.write('$line\r\n');
    } else {
      final others = settings[2]!
          .split(';')
          .where((setting) => !setting.trim().toLowerCase().startsWith('cbr'))
          .join(';');
      if (others.isNotEmpty) edited.write('${settings[1]}$others\r\n');
    }
    // A codec can have more than one line of settings.
    final opus = _opus.firstMatch(line);
    if (opus != null) edited.write('a=fmtp:${opus[1]} cbr=1\r\n');
  }
  return edited.toString();
}

final _opus = RegExp(r'^a=rtpmap:\s*(\S+)\s+opus/', caseSensitive: false);
final _settings = RegExp(r'^(a=fmtp:\s*\S+\s+)(.*)$', dotAll: true);
