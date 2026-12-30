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
  for (final line in _linesOf(sdp)) {
    if (_without(ours, line) case final kept?) edited.write('$kept\r\n');
    // A codec can have more than one line of settings.
    final opus = _opus.firstMatch(line);
    if (opus != null) edited.write('a=fmtp:${opus[1]} cbr=1\r\n');
  }
  return edited.toString();
}

final _opus = RegExp(r'^a=rtpmap:\s*(\S+)\s+opus/', caseSensitive: false);
final _settings = RegExp(r'^(a=fmtp:\s*\S+\s+)(.*)$', dotAll: true);

/// Turns off silence detection in the [parts] of the server's answer [sdp], whatever it says
/// about that. The media library stops an answer whose parts are in another order than those
/// of our offer. So this counts them, and doesn't trust the names that the server gives.
String withoutPauses(String sdp, Set<int> parts) {
  if (parts.isEmpty) return sdp;
  final edited = StringBuffer();
  var part = -1;
  for (final line in _linesOf(sdp)) {
    if (line.startsWith('m=')) part++;
    final kept = parts.contains(part) ? _without(['usedtx'], line) : line;
    if (kept != null) edited.write('$kept\r\n');
  }
  return edited.toString();
}

/// Our own settings in the server's [answer] to our [offer], for the tracks in it with
/// these names. Those in [stereo] and [steady] never pause, because that would tell the
/// media server when something is played, or even what.
String withOwnSettings(
  String answer,
  String offer, {
  required Set<String> stereo,
  required Set<String> steady,
}) => withoutPauses(
  withStereo(answer, partsOfTracks(offer, stereo.contains).contains),
  placesOfTracks(offer, {...stereo, ...steady}.contains),
);

/// Which parts of our offer [sdp] send a track that [isWanted], counted from 0.
Set<int> placesOfTracks(String sdp, bool Function(String track) isWanted) {
  final places = <int>{};
  var part = -1;
  for (final line in _linesOf(sdp)) {
    if (line.startsWith('m=')) part++;
    final track = _msid.matchAsPrefix(line)?[1];
    if (track != null && isWanted(track)) places.add(part);
  }
  return places;
}

/// As the media library splits them. A regular expression also ends lines at characters
/// that it reads on past.
Iterable<String> _linesOf(String sdp) =>
    sdp.split(RegExp('[\r\n]+')).where((line) => line.isNotEmpty);

/// Takes the settings called [names] out of a [line] of codec settings. Null if none are
/// left. Every other line stays as it is.
String? _without(List<String> names, String line) {
  final settings = _settings.firstMatch(line);
  if (settings == null) return line;
  final others = settings[2]!
      .split(';')
      .where((setting) => !names.any(setting.trim().toLowerCase().startsWith))
      .join(';');
  return others.isEmpty ? null : '${settings[1]}$others';
}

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
