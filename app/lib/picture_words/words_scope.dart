import 'package:material_ui/material_ui.dart';

import 'outgoing_words.dart';

/// Gives everything below it what reads the words in pictures on this device.
class WordsScope extends InheritedWidget {
  const WordsScope({super.key, required this.reader, required super.child});

  /// Null where the app comes without it, as on Android.
  final WordsReader? reader;

  static WordsReader? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WordsScope>()?.reader;

  @override
  bool updateShouldNotify(WordsScope old) => reader != old.reader;
}
