import 'dart:isolate';
import 'dart:typed_data';

import '../api/models.dart';
import 'file_source.dart';
import 'shown_text.dart';

/// Whether a file calls itself text and can be shown. Only its content proves that it is.
bool mayBeText(FileSource api, SharedFile file) =>
    file.size > 0 &&
    (file.size <= largestShownText || api is PartialFileSource) &&
    file.name.contains('.') &&
    _endings.contains(file.name.split('.').last.toLowerCase());

const _endings = {
  // Written by people and programs.
  'txt', 'text', 'log', 'md', 'markdown', 'rst', 'csv', 'tsv', 'srt', 'vtt',
  'diff', 'patch', 'nfo',
  // Data and settings.
  'json', 'jsonl', 'json5', 'xml', 'yaml', 'yml', 'toml', 'ini', 'cfg', 'conf',
  'config', 'properties', 'env', 'reg', 'lock', 'service', 'desktop', 'vdf',
  // Code.
  'html', 'htm', 'css', 'scss', 'js', 'mjs', 'ts', 'jsx', 'tsx', 'vue', 'svg',
  'c', 'h', 'cc', 'cpp', 'cxx', 'hpp', 'cs', 'm', 'mm', 'rs', 'go', 'zig',
  'java', 'kt', 'kts', 'gradle', 'swift', 'dart', 'py', 'rb', 'php', 'pl',
  'lua', 'r', 'hs', 'ex', 'exs', 'erl', 'clj', 'scala', 'sql', 'graphql',
  'proto', 'sh', 'bash', 'zsh', 'fish', 'ps1', 'psm1', 'bat', 'cmd', 'cmake',
  'mk', 'nix', 'tf', 'glsl', 'hlsl', 'gd', 'asm', 's', 'tex',
};

/// So that scrolling back does not load them again.
final _loaded = Expando<Map<String, SharedText>>();
const _mostLoaded = 10;

/// A text that is here already, or null.
SharedText? loadedText(FileSource api, String id) => _loaded[api]?[id];

/// Reading less than this takes no longer than a frame.
const _smallText = 50000;

/// Loads a text file, or its start if it is large. Null if it is no text. Throws what
/// [FileSource.readFile] does.
Future<SharedText?> loadText(FileSource api, SharedFile file) async {
  if (loadedText(api, file.id) case final text?) return text;
  final isCut = file.size > largestShownText;
  final bytes = isCut
      ? await (api as PartialFileSource).readStart(
          file.id,
          bytes: largestShownText,
        )
      : await api.readFile(file.id, limit: largestShownText);
  final text = await _read(bytes, isCut: isCut);
  if (text == null) return null;
  final all = _loaded[api] ??= {};
  if (all.length >= _mostLoaded) all.remove(all.keys.first);
  return all[file.id] = text;
}

Future<SharedText?> _read(Uint8List bytes, {required bool isCut}) async =>
    bytes.length <= _smallText
    ? readSharedText(bytes, isCut: isCut)
    : Isolate.run(() => readSharedText(bytes, isCut: isCut));
