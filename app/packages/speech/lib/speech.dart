import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'src/library.dart' as rust;
import 'src/resample.dart';

/// Samples a second, in all speech. It has one channel of 16-bit samples.
const speechRate = 48000;

/// The most characters of a text that are spoken, about 40 seconds. The rest is left out,
/// because the sound comes all at once.
const longestText = 500;

String _shortened(String text) {
  if (text.length <= longestText) return text;
  // Not in the middle of a character that takes two places.
  final isSplit = text.codeUnitAt(longestText - 1) & 0xfc00 == 0xd800;
  return text.substring(0, isSplit ? longestText - 1 : longestText);
}

/// A voice that works without a network.
@immutable
class SpeechVoice {
  const SpeechVoice({
    required this.id,
    required this.name,
    required this.language,
  });

  /// What the system calls it. It means nothing on another device.
  final String id;
  final String name;

  /// Such as `en-US`.
  final String language;

  @override
  bool operator ==(Object other) =>
      other is SpeechVoice &&
      other.id == id &&
      other.name == name &&
      other.language == language;
  @override
  int get hashCode => Object.hash(id, name, language);
}

/// Why a text can't be spoken. It never holds the text.
enum SpeechProblem implements Exception {
  /// This device has no voice that works without a network.
  noVoice,

  /// The system did not answer in time. The first text after a start can take long.
  tooSlow,
  failed,
}

/// Turns text into sound on this device. Nothing is sent, played, kept or logged here.
abstract interface class SpeechMaker {
  factory SpeechMaker.forThisSystem() => Platform.isAndroid
      ? const PhoneSpeechMaker()
      : const _DesktopSpeechMaker();

  /// The voices to choose from. Empty if there are none.
  Future<List<SpeechVoice>> voices();

  /// Speaks [text] with the voice that has the id [voiceId], or with the system's own choice
  /// if that is null or gone. [speed] is how many times faster than usual, from 0.5 to 3.
  ///
  /// Only the first [longestText] characters are spoken. Throws a [SpeechProblem].
  Future<Int16List> speak(String text, {String? voiceId, double speed = 1});
}

class _DesktopSpeechMaker implements SpeechMaker {
  const _DesktopSpeechMaker();

  @override
  Future<List<SpeechVoice>> voices() =>
      Isolate.run(_voices, debugName: 'speech');

  static List<SpeechVoice> _voices() {
    final words = rust.voices();
    final String text;
    try {
      text = utf8.decode(words.text.asTypedList(words.length));
    } finally {
      rust.freeWords(words.text, words.length);
    }
    final lines = text.split('\n');
    return [
      for (var i = 0; i + 2 < lines.length; i += 3)
        SpeechVoice(id: lines[i], name: lines[i + 1], language: lines[i + 2]),
    ];
  }

  @override
  Future<Int16List> speak(String text, {String? voiceId, double speed = 1}) =>
      Isolate.run(
        () => _speak(_shortened(text), voiceId ?? '', speed),
        debugName: 'speech',
      );

  static Int16List _speak(String text, String voiceId, double speed) =>
      using((arena) {
        (Pointer<Uint8>, int) copy(String text) {
          final bytes = utf8.encode(text);
          // One more, because an empty piece of memory may have no place.
          final pointer = arena<Uint8>(bytes.length + 1);
          pointer.asTypedList(bytes.length).setAll(0, bytes);
          return (pointer, bytes.length);
        }

        final (words, length) = copy(text);
        final (voice, voiceLength) = copy(voiceId);
        final spoken = rust.speak(words, length, voice, voiceLength, speed);
        if (spoken.status == 1) throw SpeechProblem.noVoice;
        if (spoken.status == 3) throw SpeechProblem.tooSlow;
        if (spoken.status != 0) throw SpeechProblem.failed;
        try {
          return resample(
            spoken.sound.asTypedList(spoken.length),
            from: spoken.rate,
            to: speechRate,
          );
        } finally {
          rust.freeSound(spoken.sound, spoken.length);
        }
      });
}

/// The voices of a phone. SpeechChannel.kt leaves out those that need a network.
@visibleForTesting
class PhoneSpeechMaker implements SpeechMaker {
  const PhoneSpeechMaker();

  static const _channel = MethodChannel('null9/speech');

  /// SpeechChannel.kt gives up after 20 seconds.
  static const _longestWait = Duration(seconds: 25);

  @override
  Future<List<SpeechVoice>> voices() async {
    final voices = await _ask<List<Object?>>('voices');
    return [
      for (final voice in voices.cast<Map<Object?, Object?>>())
        SpeechVoice(
          id: voice['id']! as String,
          name: voice['name']! as String,
          language: voice['language']! as String,
        ),
    ];
  }

  @override
  Future<Int16List> speak(
    String text, {
    String? voiceId,
    double speed = 1,
  }) async {
    final spoken = await _ask<Map<Object?, Object?>>('speak', {
      'text': _shortened(text),
      'voice': voiceId,
      'speed': speed.clamp(0.5, 3.0),
    });
    final rate = spoken['rate']! as int;
    // A copy, because the bytes may begin at an odd place.
    final bytes = Uint8List.fromList(spoken['sound']! as Uint8List);
    return Isolate.run(
      () => resample(
        bytes.buffer.asInt16List(0, bytes.length ~/ 2),
        from: rate,
        to: speechRate,
      ),
      debugName: 'speech',
    );
  }

  static Future<T> _ask<T extends Object>(
    String method, [
    Object? arguments,
  ]) async {
    try {
      final answer = await _channel
          .invokeMethod<T>(method, arguments)
          .timeout(_longestWait);
      return answer ?? (throw SpeechProblem.failed);
    } on PlatformException catch (error) {
      throw error.code == 'no_voice'
          ? SpeechProblem.noVoice
          : SpeechProblem.failed;
    } on MissingPluginException {
      throw SpeechProblem.failed;
    } on TimeoutException {
      throw SpeechProblem.tooSlow;
    }
  }
}
