import 'dart:convert';

import '../api/host_info.dart' show hiddenCharacters;
import 'save_exception.dart';

const _longestName = 255;
const _longestPath = 1024;
const _deepest = 32;

/// What Windows gives a meaning to, control characters, and those that turn text around.
final _unsafe = RegExp(
  r'[\x00-\x1F\x7F-\x9F\u061C\u200E\u200F\u2028-\u202E\u2066-\u2069*?"<>|]',
);

/// Windows takes these for devices, with any ending.
final _devices = RegExp(
  r'^(con|prn|aux|nul|conin\$|conout\$|(com|lpt)[0-9¹²³]) *(\.|$)',
  caseSensitive: false,
);

/// Shortcuts, which start what they name, and files that a system reads by itself. Windows can
/// send a person's sign-in to a stranger's server for some of them, once their folder is open.
/// The mark for files from the internet stops neither.
final _actsByItself = RegExp(
  r'(\.(lnk|url|website|pif|scf|appref-ms|library-ms|search-ms|searchconnector-ms|desktop)'
  r'|^desktop\.ini|^autorun\.inf|^\.directory'
  // A folder with such a number is shown as a part of Windows.
  r'|\.\{[0-9a-f-]+\})$',
  caseSensitive: false,
);

/// The folders and the name of a file in a save, once it is sure that they lead nowhere else
/// on any system. The rules are the same everywhere, so that everyone who takes a save sees
/// the same. Throws a [SaveRefused].
List<String> partsOfSavePath(String path) {
  final parts = path.split('/');
  // A colon names a drive, or a hidden part of a file.
  if (path.contains(RegExp(r'[\\:]')) ||
      parts.any((part) => part.isEmpty || part == '.' || part == '..')) {
    throw SaveRefused(SaveProblem.leadsElsewhere, path);
  }
  if (parts.length > _deepest ||
      utf8.encode(path).length > _longestPath ||
      parts.any(_isBad)) {
    throw SaveRefused(SaveProblem.badName, path);
  }
  if (parts.any(_actsByItself.hasMatch)) {
    throw SaveRefused(SaveProblem.actsByItself, path);
  }
  return parts;
}

bool _isBad(String name) =>
    utf8.encode(name).length > _longestName ||
    // Windows drops these, and then it is another name.
    name.endsWith('.') ||
    name.endsWith(' ') ||
    name.contains(_unsafe) ||
    name.contains(_devices);

/// The name of a file in a save, for the screen. What can't be seen becomes a box.
String shownSaveName(String name) {
  const longest = 200;
  final shown = name.replaceAll(hiddenCharacters, '□').runes;
  return shown.length <= longest
      ? String.fromCharCodes(shown)
      : '${String.fromCharCodes(shown.take(longest))}…';
}
