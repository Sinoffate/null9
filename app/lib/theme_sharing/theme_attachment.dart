import 'dart:convert';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../files/file_source.dart';
import '../files/outgoing_file.dart';
import '../theme/look.dart';
import '../theme/theme_file.dart';

/// Whether a file calls itself a theme and is small enough to load. Only its content
/// proves that it is one.
bool mayBeTheme(SharedFile file) =>
    file.size <= largestThemeFile &&
    file.name.toLowerCase().endsWith('.$themeEnding');

/// [theme] as a file to send with a message.
OutgoingFile themeAttachment(Look theme) {
  final bytes = utf8.encode(writeTheme(theme));
  return OutgoingFile(
    name: '${themeFileName(theme)}.$themeEnding',
    size: bytes.length,
    open: () => Stream.value(bytes),
  );
}

/// So that scrolling back does not load them again.
final _loaded = Expando<Map<String, Look>>();
const _mostLoaded = 20;

/// A theme that is here already, or null.
Look? loadedTheme(FileSource api, String id) => _loaded[api]?[id];

/// Loads a shared theme with [read], and keeps it under [id]. Throws an [ApiException] or
/// a [ThemeFileException].
Future<Look> loadTheme(
  FileSource api,
  String id,
  Future<List<int>> Function() read,
) async {
  final theme = await readTheme(await read());
  keepLoadedTheme(api, id, theme);
  return theme;
}

/// So that [theme] does not have to load.
void keepLoadedTheme(FileSource api, String id, Look theme) {
  final all = _loaded[api] ??= {};
  if (all.length >= _mostLoaded) all.remove(all.keys.first);
  all[id] = theme;
}
