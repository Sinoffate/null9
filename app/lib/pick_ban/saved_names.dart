import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../state/settings.dart';

const _prefix = 'pick_ban.names.';

/// A list of maps or characters that someone typed once.
@immutable
class SavedNames {
  const SavedNames({
    required this.id,
    required this.title,
    required this.names,
  });

  /// Null for anything that this app did not write.
  static SavedNames? fromJson(String id, Object? json) => switch (json) {
    {'title': final String title, 'names': final List<Object?> names}
        when names.every((name) => name is String) =>
      SavedNames(id: id, title: title, names: names.cast()),
    _ => null,
  };

  final String id;
  final String title;
  final List<String> names;

  Map<String, Object?> toJson() => {'title': title, 'names': names};
}

/// The lists on this device, whoever is signed in. They are not about a server.
extension SavedNameLists on Settings {
  /// By title. One that can't be read is left out.
  List<SavedNames> get savedNames => [
    for (final key in choicesWith(_prefix))
      ?_read(key.substring(_prefix.length), choice<String>(key)),
  ]..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));

  /// In place of the one with the same id.
  void saveNames(SavedNames list) =>
      setChoice('$_prefix${list.id}', jsonEncode(list));

  void deleteNames(String id) => setChoice('$_prefix$id', null);
}

SavedNames? _read(String id, String? text) {
  try {
    return SavedNames.fromJson(id, jsonDecode(text ?? ''));
  } on FormatException {
    return null;
  }
}
