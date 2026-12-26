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
String withConstantBitrate(String sdp) {
  final edited = <String>[];
  for (final section in sdp.split(RegExp('^(?=m=)', multiLine: true))) {
    var text = section;
    for (final opus in _opus.allMatches(section)) {
      final settings = RegExp(
        '^a=fmtp:${opus[1]} ([^\r\n]*)\r?\n',
        multiLine: true,
      );
      final others = [
        for (final setting in (settings.firstMatch(text)?[1] ?? '').split(';'))
          if (setting.trim().isNotEmpty && !setting.trim().startsWith('cbr='))
            setting.trim(),
      ];
      text = text
          .replaceAll(settings, '')
          .replaceFirst(
            opus[0]!,
            '${opus[0]}a=fmtp:${opus[1]} ${[...others, 'cbr=1'].join(';')}\r\n',
          );
    }
    edited.add(text);
  }
  return edited.join();
}

final _opus = RegExp(
  '^a=rtpmap:(\\d+) opus/[^\r\n]*\r?\n',
  multiLine: true,
  caseSensitive: false,
);
