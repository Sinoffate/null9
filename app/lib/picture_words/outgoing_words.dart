import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../files/outgoing_file.dart';

/// Reads the words in pictures one after another, because each takes much of the memory and
/// the processor.
class WordsReader {
  WordsReader(this._read);

  /// Answers in a few seconds at most, with nothing if it can't tell. See `PictureWords`.
  final Future<String> Function(Uint8List file) _read;
  Future<void> _last = Future.value();

  Future<String> _next(OutgoingFile file, bool Function() isWanted) {
    final words = _last.then((_) async {
      if (!isWanted()) return '';
      try {
        final bytes = BytesBuilder(copy: false);
        await file.open().forEach(bytes.add);
        return await _read(bytes.takeBytes());
      } on Exception {
        // Sending it says what is wrong with the file.
        return '';
      }
    });
    _last = words;
    return words;
  }
}

/// The words in a picture that someone adds to a message, read from exactly the bytes that are
/// sent. A picture that was changed is another [OutgoingFile], so it is read again.
class OutgoingWords extends ChangeNotifier {
  OutgoingWords(WordsReader reader, OutgoingFile file) {
    unawaited(reader._next(file, () => isReading).then(_settle));
  }

  final _settled = Completer<void>();
  String _text = '';
  bool _areOut = false;

  bool get isReading => !_settled.isCompleted;

  /// Completes once it is clear which words there are.
  Future<void> get settled => _settled.future;

  /// What the device read, as plain text. Empty if there is nothing, or it took too long.
  String get text => _text;

  int get count => RegExp(r'\S+').allMatches(_text).length;

  /// Whether the person took them out.
  bool get areOut => _areOut;
  set areOut(bool areOut) {
    if (areOut == _areOut) return;
    _areOut = areOut;
    notifyListeners();
  }

  /// What goes with the picture. Nothing if this is empty.
  String get toSend => _areOut ? '' : _text;

  /// Goes on without words if they are not there yet.
  void giveUp() => _settle('');

  void _settle(String text) {
    if (!isReading) return;
    _text = text;
    _settled.complete();
    notifyListeners();
  }
}

const _patience = Duration(seconds: 3);

/// Waits until the device read the pictures among [files]. It gives up on all of them together,
/// so that many pictures don't take longer than one.
Future<void> waitForWords(List<OutgoingFile> files) async {
  final all = [for (final file in files) ?file.words];
  if (all.isEmpty) return;
  final patience = Timer(_patience, () {
    for (final words in all) {
      words.giveUp();
    }
  });
  await Future.wait([for (final words in all) words.settled]);
  patience.cancel();
}
