import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../state/settings.dart';

/// The lines of [text], without empty ones. One that is there already, whatever its
/// capitals, is left out.
List<String> linesIn(String text) {
  final seen = <String>{};
  return [
    for (final line in text.split(RegExp(r'[\r\n]+')))
      if (line.trim() case final line
          when line.isNotEmpty && seen.add(line.toLowerCase()))
        line,
  ];
}

/// Something that a person typed once, one on each line, such as maps to play.
@immutable
class SavedList {
  const SavedList({required this.id, required this.title, required this.lines});

  /// Null for anything that this app did not write.
  static SavedList? _read(String id, String? text) {
    try {
      return switch (jsonDecode(text ?? '')) {
        {'title': final String title, 'lines': final List<Object?> lines}
            when lines.every((line) => line is String) =>
          SavedList(id: id, title: title, lines: lines.cast()),
        _ => null,
      };
    } on FormatException {
      return null;
    }
  }

  final String id;
  final String title;
  final List<String> lines;

  /// Whether a person gave it its title.
  bool get hasTitle => id != SavedLists._untitledId;

  Map<String, Object?> toJson() => {'title': title, 'lines': lines};
}

/// The lists of one kind on this device, whoever is signed in. They are not about a server.
class SavedLists {
  const SavedLists(this._settings, this._kind);

  /// The title of a list that was used without one.
  static const untitled = 'Last list';
  static const _untitledId = 'last';

  final Settings _settings;
  final String _kind;

  String get _prefix => 'lists.$_kind.';
  String get _lastKey => 'last_list.$_kind';

  /// By title. One that can't be read is left out.
  List<SavedList> get all => [
    for (final key in _settings.choicesWith(_prefix))
      ?SavedList._read(
        key.substring(_prefix.length),
        _settings.choice<String>(key),
      ),
  ]..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));

  SavedList? withId(String? id) =>
      all.where((list) => list.id == id).firstOrNull;

  /// The one that was used last.
  SavedList? get last => withId(_settings.choice<String>(_lastKey));

  /// In place of the one with the same id.
  void save(SavedList list) =>
      _settings.setChoice('$_prefix${list.id}', jsonEncode(list));

  /// In place of the one with the same title. Answers with its id.
  String saveAs(String title, List<String> lines) {
    final same = all
        .where((list) => list.title.toLowerCase() == title.toLowerCase())
        .firstOrNull;
    final id = same?.id ?? '${DateTime.now().microsecondsSinceEpoch}';
    save(SavedList(id: id, title: title, lines: lines));
    return id;
  }

  void delete(String id) => _settings.setChoice('$_prefix$id', null);

  /// Keeps [lines] for the next time, in the list with this [id] if there is one.
  void use(String? id, List<String> lines) {
    final list = withId(id);
    save(
      SavedList(
        id: list?.id ?? _untitledId,
        title: list?.title ?? untitled,
        lines: lines,
      ),
    );
    _settings.setChoice(_lastKey, list?.id ?? _untitledId);
  }
}
