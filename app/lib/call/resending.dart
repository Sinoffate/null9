import 'dart:io';

/// Offers the server to send voice packets again that got lost on the way to it.
///
/// The media library can do this, but its offers don't mention it. The kit adds it only
/// when a call uses one connection for both directions, and ours uses two. The other way,
/// from the server to us, already has it. See `docs/voice-settings.md`.
String withVoiceResending(String offer) => offer.replaceAllMapped(
  _opus,
  (match) => '${match[1]}a=rtcp-fb:${match[2]} nack\r\n',
);

/// An Opus line that is not followed by the line we add.
final _opus = RegExp(
  r'^(a=rtpmap:(\d+) opus/[^\r\n]*\r\n)(?!a=rtcp-fb:\2 nack\r\n)',
  multiLine: true,
);

/// Whether to offer this at all. Resent packets come late, and only the Windows and Linux
/// builds wait long enough for them, as `native/fix_flutter_webrtc.cmake` says. Without
/// that wait, tests had more missing sound with resending than without.
final waitsForResentVoice = Platform.isWindows || Platform.isLinux;
