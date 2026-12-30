import 'dart:typed_data';

import 'package:voice_messages/voice_messages.dart';

import '../files/file_source.dart';
import '../api/models.dart';
import '../api/null9_api.dart';
import '../files/outgoing_file.dart';

final _name = RegExp(r'^voice-message-(\d{1,2})m([0-5]\d)s\.ogg$');

/// How long a file says that it is, if it calls itself a voice message and is small enough
/// to load. Only its content proves that it is one, and how long.
///
/// The length is in the name so that people see it before anything loads, also in an app
/// that shows it as any other file.
Duration? claimedLength(SharedFile file) {
  final match = _name.firstMatch(file.name);
  if (match == null || file.size > largestVoiceMessage) return null;
  final length = Duration(
    minutes: int.parse(match[1]!),
    seconds: int.parse(match[2]!),
  );
  return length <= longestVoiceMessage ? length : null;
}

/// [bytes] of [length] as a file to send with a message.
OutgoingFile voiceFile(Uint8List bytes, Duration length) {
  // Never "0 seconds".
  final all = (length.inMilliseconds / 1000).round().clamp(
    1,
    longestVoiceMessage.inSeconds,
  );
  final seconds = '${all % 60}'.padLeft(2, '0');
  return OutgoingFile(
    name: 'voice-message-${all ~/ 60}m${seconds}s.ogg',
    size: bytes.length,
    open: () => Stream.value(bytes),
  );
}

/// As a clock shows it, such as 1:05.
String clock(Duration length) =>
    '${length.inMinutes}:${'${length.inSeconds % 60}'.padLeft(2, '0')}';

/// As a screen reader should say it.
String lengthInWords(Duration length) {
  String count(int number, String unit) =>
      '$number $unit${number == 1 ? '' : 's'}';
  final minutes = length.inMinutes, seconds = length.inSeconds % 60;
  return [
    if (minutes > 0) count(minutes, 'minute'),
    if (seconds > 0 || minutes == 0) count(seconds, 'second'),
  ].join(' ');
}

/// So that playing one again does not load it again.
final _loaded = Expando<Map<String, VoiceMessage>>();
const _mostLoaded = 5;

/// A message that is here already, or null.
VoiceMessage? loadedVoice(FileSource api, String id) => _loaded[api]?[id];

/// Loads and checks a shared voice message. Null if it is none. Throws an [ApiException].
Future<VoiceMessage?> loadVoice(FileSource api, String id) async {
  final message = await VoiceMessage.read(
    await api.readFile(id, limit: largestVoiceMessage),
  );
  if (message == null) return null;
  final all = _loaded[api] ??= {};
  if (all.length >= _mostLoaded) all.remove(all.keys.first);
  return all[id] = message;
}
