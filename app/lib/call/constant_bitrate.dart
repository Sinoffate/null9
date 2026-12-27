// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'package:livekit_client/livekit_client.dart';
import 'package:livekit_client/src/core/signal_client.dart';
import 'package:livekit_client/src/internal/events.dart';

import 'call_socket.dart';

/// Makes all voice packets the same size while someone talks, so that their sizes say
/// nothing about the words. See `docs/voice-settings.md`.
///
/// The Opus encoder does this when the other side asks for it, and LiveKit's server never
/// asks, so this adds it to each of the server's answers. For music, it also
/// takes out silence detection. The kit can only choose that before it sends anything.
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
/// With [isForMusic], it also turns off silence detection, which can cut off quiet notes. Not
/// stereo: the microphone has one channel, and a second one only takes half of the bitrate.
String withConstantBitrate(String sdp, {bool isForMusic = false}) {
  final ours = ['cbr', if (isForMusic) 'usedtx'];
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
    if (opus != null) edited.write('a=fmtp:${opus[1]} cbr=1\r\n');
  }
  return edited.toString();
}

final _opus = RegExp(r'^a=rtpmap:\s*(\S+)\s+opus/', caseSensitive: false);
final _settings = RegExp(r'^(a=fmtp:\s*\S+\s+)(.*)$', dotAll: true);

/// Asks for two channels of Opus in the parts of [sdp] that [isStereo] names by their
/// `a=mid`. Whoever sends or receives one of them then uses both. Everything else stays
/// as it is.
String withStereo(String sdp, bool Function(String mid) isStereo) =>
    sdp.splitMapJoin(
      _part,
      onMatch: (part) {
        final text = part[0]!;
        final mid = _mid.firstMatch(text)?[1];
        return mid == null || !isStereo(mid)
            ? text
            : text.replaceAllMapped(
                _opusLine,
                (line) => '${line[0]}a=fmtp:${line[1]} stereo=1\r\n',
              );
      },
    );

/// The `a=mid` of each part of [sdp] whose `a=msid` line names a track that [isWanted].
Set<String> partsOfTracks(String sdp, bool Function(String track) isWanted) => {
  for (final part in _part.allMatches(sdp))
    if (_msid.firstMatch(part[0]!)?[1] case final track? when isWanted(track))
      ?_mid.firstMatch(part[0]!)?[1],
};

final _part = RegExp(
  r'^m=.*?(?=^m=|(?![\s\S]))',
  multiLine: true,
  dotAll: true,
);
final _mid = RegExp(r'^a=mid:(\S+)', multiLine: true);
final _msid = RegExp(r'^a=msid:\S+ (\S+)', multiLine: true);
final _opusLine = RegExp(
  r'^a=rtpmap:\s*(\S+)\s+opus/[^\r\n]*\r?\n',
  caseSensitive: false,
  multiLine: true,
);
