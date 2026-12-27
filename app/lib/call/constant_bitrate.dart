// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'package:livekit_client/livekit_client.dart';
import 'package:livekit_client/src/core/signal_client.dart';
import 'package:livekit_client/src/internal/events.dart';

import 'call_socket.dart';

/// Makes all voice packets the same size while someone talks, so that their sizes say
/// nothing about the words. See `docs/voice-settings.md`.
///
/// The Opus encoder does this when the other side asks for it, and LiveKit's server never
/// asks, so this adds it to each of the server's answers. The same goes for music, which
/// LiveKit's kit has no setting for.
class ConstantBitrateSignals extends SignalClient {
  ConstantBitrateSignals({bool Function()? isForMusic})
    : _edited = _EditedSignals(isForMusic ?? () => false),
      super(CallSocket.connect);

  final _EditedSignals _edited;

  @override
  EventsEmitter<SignalEvent> get events => _edited;
}

/// Edits each answer before anything in the kit sees it.
class _EditedSignals extends EventsEmitter<SignalEvent> {
  _EditedSignals(this._isForMusic);

  final bool Function() _isForMusic;

  @override
  void emit(SignalEvent event) {
    if (event is SignalAnswerEvent) {
      event.sd.sdp = withConstantBitrate(
        event.sd.sdp ?? '',
        isForMusic: _isForMusic(),
      );
    }
    super.emit(event);
  }
}

/// Asks for a constant bitrate wherever [sdp], which describes a connection, uses Opus.
///
/// A dishonest server may write it so that the media library reads it differently from
/// us. So this first removes all it says on the subject, whichever codec that is for.
///
/// With [isForMusic], it also asks for Opus's way of sending music, which the media library
/// uses for two channels only. Silence detection is off then, because it can cut off quiet
/// notes.
String withConstantBitrate(String sdp, {bool isForMusic = false}) {
  final ours = [
    'cbr',
    if (isForMusic) ...['stereo', 'usedtx'],
  ];
  final edited = StringBuffer();
  for (final line in sdp.split(RegExp('[\r\n]+'))) {
    if (line.isEmpty) continue;
    final settings = _settings.firstMatch(line);
    if (settings == null) {
      edited.write('$line\r\n');
    } else {
      final others = settings[2]!
          .split(';')
          .where(
            (setting) => !ours.any(setting.trim().toLowerCase().startsWith),
          )
          .join(';');
      if (others.isNotEmpty) edited.write('${settings[1]}$others\r\n');
    }
    // A codec can have more than one line of settings.
    final opus = _opus.firstMatch(line);
    if (opus != null) {
      edited.write(
        'a=fmtp:${opus[1]} cbr=1${isForMusic ? ';stereo=1' : ''}\r\n',
      );
    }
  }
  return edited.toString();
}

final _opus = RegExp(r'^a=rtpmap:\s*(\S+)\s+opus/', caseSensitive: false);
final _settings = RegExp(r'^(a=fmtp:\s*\S+\s+)(.*)$', dotAll: true);
