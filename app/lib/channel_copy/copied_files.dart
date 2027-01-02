import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../files/file_saver.dart';
import '../files/image_check.dart';
import '../screens/parts.dart' show dayInWords;

/// How a page shows a file.
enum Show { picture, sound, video, none }

/// What a file is, by its content.
@immutable
class FileKind {
  const FileKind(this.show, this.ending, this.endings, {this.facts});

  /// How much of the start of a file [FileKind.of] needs. Phones put a small picture, and
  /// more, before the size of a photo.
  static const enough = 512 * 1024;

  /// Not one of those that the app knows.
  static const unknown = FileKind(Show.none, 'saved', {'saved'});

  final Show show;

  /// What the name gets if it has none of the [endings].
  final String ending;
  final Set<String> endings;

  /// The size of a picture.
  final ImageFacts? facts;

  /// By the start of a file.
  factory FileKind.of(Uint8List start) {
    if (readImageFacts(start) case final facts?) {
      return switch (facts.format) {
        ImageFormat.jpeg => FileKind(Show.picture, 'jpg', const {
          'jpg',
          'jpeg',
        }, facts: facts),
        ImageFormat.png => FileKind(Show.picture, 'png', const {
          'png',
        }, facts: facts),
        ImageFormat.gif => FileKind(Show.picture, 'gif', const {
          'gif',
        }, facts: facts),
        ImageFormat.webp => FileKind(Show.picture, 'webp', const {
          'webp',
        }, facts: facts),
      };
    }
    bool has(int offset, String text) => startsWithBytes(start, offset, text);
    if (has(0, 'OggS')) {
      return const FileKind(Show.sound, 'ogg', {'ogg', 'oga', 'opus'});
    }
    if (has(0, 'fLaC')) return const FileKind(Show.sound, 'flac', {'flac'});
    if (has(0, 'RIFF') && has(8, 'WAVE')) {
      return const FileKind(Show.sound, 'wav', {'wav'});
    }
    if (has(0, 'ID3') || _isMp3(start)) {
      return const FileKind(Show.sound, 'mp3', {'mp3'});
    }
    if (has(4, 'ftyp')) {
      if (has(8, 'M4A ') || has(8, 'M4B ')) {
        return const FileKind(Show.sound, 'm4a', {'m4a', 'm4b'});
      }
      if (_videoBrands.any((brand) => has(8, brand))) {
        return const FileKind(Show.video, 'mp4', {'mp4', 'm4v', 'mov'});
      }
    }
    if (has(0, '\x1A\x45\xDF\xA3')) {
      final head = latin1.decode(
        Uint8List.sublistView(start, 0, start.length.clamp(0, 64)),
      );
      if (head.contains('webm')) {
        return const FileKind(Show.video, 'webm', {'webm'});
      }
      if (head.contains('matroska')) {
        return const FileKind(Show.video, 'mkv', {'mkv'});
      }
    }
    return unknown;
  }

  static const _videoBrands = [
    'isom', 'iso2', 'iso4', 'iso5', 'iso6', 'mp41', 'mp42', 'avc1', //
    'dash', 'M4V ', 'qt  ', '3gp',
  ];

  /// Without a tag, only two frames in a row prove it.
  static bool _isMp3(Uint8List bytes) {
    final first = _mp3Frame(bytes, 0);
    return first != null && _mp3Frame(bytes, first) != null;
  }

  /// How long the frame at [at] is, or null if there is none.
  static int? _mp3Frame(Uint8List bytes, int at) {
    if (at + 4 > bytes.length || bytes[at] != 0xFF) return null;
    final version = (bytes[at + 1] >> 3) & 3;
    // Always the third layer.
    if (bytes[at + 1] & 0xE6 != 0xE2 || version == 1) return null;
    const newer = [
      32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, //
    ];
    const older = [8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160];
    final rate = bytes[at + 2] >> 4, samples = (bytes[at + 2] >> 2) & 3;
    if (rate == 0 || rate == 15 || samples == 3) return null;
    final perSecond =
        const [44100, 48000, 32000][samples] ~/ const [4, 1, 2, 1][version];
    final kbits = (version == 3 ? newer : older)[rate - 1];
    return (version == 3 ? 144000 : 72000) * kbits ~/ perSecond +
        ((bytes[at + 2] >> 1) & 1);
  }

  static Future<FileKind> ofFile(File file) async {
    final open = await file.open();
    try {
      return FileKind.of(await open.read(enough));
    } finally {
      await open.close();
    }
  }
}

/// Windows gives these a meaning, with any ending.
final _reserved = RegExp(
  r'^(con|prn|aux|nul|conin\$|conout\$|(com|lpt)[0-9\u00B9\u00B2\u00B3])[. ]*(\.|$)',
  caseSensitive: false,
);

/// In bytes. Many programs on Windows open no file whose whole path is longer than 260
/// characters.
const _longest = 80;

/// [name] as something that can be the name of a file anywhere. It never leads elsewhere, looks
/// like something else, or hides.
String _plainName(String name) {
  final plain = safeFileName(name)
      // Signs that nobody sees.
      .replaceAll(RegExp(r'[\p{Cf}\p{Zl}\p{Zp}]', unicode: true), '')
      .replaceAll(RegExp(r'\p{Cs}', unicode: true), '_')
      .trim()
      .replaceFirst(RegExp(r'[. ]+$'), '');
  if (plain.isEmpty) return 'file';
  return plain.startsWith('.') || _reserved.hasMatch(plain) ? '_$plain' : plain;
}

/// As many whole characters of [text] as fit into [most] bytes.
String _shortened(String text, int most) {
  final kept = StringBuffer();
  var size = 0;
  for (final rune in text.runes) {
    final one = String.fromCharCode(rune);
    size += utf8.encode(one).length;
    if (size > most) break;
    kept.write(one);
  }
  return '$kept'.trimRight();
}

/// Gives out names in one folder, each only once.
class FileNames {
  /// Small, because most disks don't tell `a` from `A`.
  final _taken = <String>{};

  /// Whether nothing had [name] yet.
  bool take(String name) => _taken.add(name.toLowerCase());

  /// A name for a file that whoever shared it called [name]. Only what the app knows by its
  /// content keeps an ending that opens something.
  String nameFor(String name, FileKind kind) {
    var stem = _plainName(name);
    var ending = '.${kind.ending}';
    if (kind.show != Show.none) {
      final dot = stem.lastIndexOf('.');
      if (dot > 0 &&
          kind.endings.contains(stem.substring(dot + 1).toLowerCase())) {
        ending = stem.substring(dot);
        stem = stem.substring(0, dot);
      }
    } else {
      // The old ending stays in front of the new one, also in a long name.
      final dot = stem.lastIndexOf('.');
      if (dot > 0 && stem.length - dot <= 12) {
        ending = '${stem.substring(dot)}$ending';
        stem = stem.substring(0, dot);
      }
    }
    stem = _shortened(stem, _longest);
    for (var number = 1; ; number++) {
      final full = '$stem${number == 1 ? '' : ' ($number)'}$ending';
      if (take(full)) return full;
    }
  }
}

/// What the folder of a copy is called.
String folderName(String channel, DateTime day) =>
    '${_shortened(_plainName(channel), 60)}, ${dayInWords(day, withYear: true)}';

/// Why a file is not in the copy.
enum WhyMissing { tooLarge, cleared, gone, unreadable }

/// What became of a file. One that nothing is known of was not reached yet.
@immutable
sealed class CopiedFile {
  const CopiedFile();
}

class SavedFile extends CopiedFile {
  const SavedFile(this.folder, this.name, this.kind);
  final String folder;
  final String name;
  final FileKind kind;
}

class MissingFile extends CopiedFile {
  const MissingFile(this.why);
  final WhyMissing why;
}
