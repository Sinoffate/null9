import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _gates = 'lib/call/gated_tracks.dart';
const _steady = 'lib/call/steady_recording.dart';
const _test = 'lib/call/microphone_test.dart';
const _incoming = 'lib/call/incoming_tracks.dart';
const _phone = 'lib/call/phone_screen.dart';
const _calls = 'lib/call/livekit_call_service.dart';
const _check = 'lib/call/livekit_check_room.dart';

/// Every way to get a microphone, or to open one that is closed, and the files that may.
///
/// - [_gates] has the tracks that tell `MicrophoneUse` when they open and close. The other
///   ones in there carry sounds of the app or the picture of a screen.
/// - [_steady] sends nothing, so it may stay open while the noise remover rests.
/// - [_test] tells `MicrophoneUse` itself.
/// - [_incoming] has the tracks of others.
/// - [_phone] makes an empty stream, and Android puts the picture of the screen into it. No
///   sound ever goes in there.
/// - [_calls] opens what the kit calls the `mediaStreamTrack` of a track. That of a
///   microphone is always one from [_gates].
/// - [_check] opens its microphone in the same way, and it is from [_gates] too. What it listens
///   to is the track that came back from the server, which is no microphone.
final _ways = <RegExp, Set<String>>{
  RegExp('getUserMedia|getDisplayMedia|mediaDevices'): {},
  RegExp(r'\bcreateStream\('): {_gates},
  RegExp(r'LocalAudioTrack(\.create)?\('): {_test},
  RegExp('(extends|implements|with) LocalAudioTrack'): {_gates},
  RegExp(r'\bget(Audio)?Tracks\('): {_gates, _steady},
  RegExp('createLocalMediaStream'): {_phone},
  RegExp('createAudioTrack'): {},
  RegExp('setMicrophoneEnabled|setSourceEnabled'): {},
  RegExp('FastConnect|PreConnect|preConnect'): {},
  RegExp('mediaStreamTrackSetEnable'): {},
  RegExp('MediaStreamTrackNative'): {_incoming},
  RegExp('setProcessor|setProcessedTrack|TrackProcessor'): {},
  RegExp('addAudioRenderer|MediaRecorder|createVisualizer'): {_gates, _check},
  // Closing is always fine. Opening is, through a track that knows of the noise remover.
  RegExp(r'(?<!mediaStreamTrack)[!?]?\.enabled\s*(\?\?)?=(?!=)(?!\s*false\b)'):
      {_gates, _incoming, _calls, _check},
  RegExp(r'\b(sender|receiver)[!?]?\.track[!?]?\s*\.'): {_incoming},
};

void main() {
  test('nothing opens a microphone behind the back of the noise remover', () {
    final files =
        [
              Directory('lib'),
              for (final package in Directory('packages').listSync())
                Directory('${package.path}/lib'),
            ]
            .where((folder) => folder.existsSync())
            .expand((folder) => folder.listSync(recursive: true))
            .whereType<File>()
            .where((file) => file.path.endsWith('.dart'));
    expect(files.length, greaterThan(100));

    final found = {for (final way in _ways.keys) way: <String>{}};
    for (final file in files) {
      final code = file
          .readAsLinesSync()
          .where((line) => !line.trimLeft().startsWith('//'))
          .join('\n');
      final path = file.path.replaceAll(r'\', '/');
      for (final way in _ways.keys) {
        if (way.hasMatch(code)) found[way]!.add(path);
      }
    }
    for (final MapEntry(key: way, value: allowed) in _ways.entries) {
      expect(
        found[way],
        allowed,
        reason:
            'These files use "${way.pattern}". While the noise remover rests, a '
            'microphone is silent, so use a GatedMicrophone, or tell MicrophoneUse '
            'before the microphone opens and after it has closed. Then add the file '
            'here, or take it out if it does not do so any more.',
      );
    }
  });
}
