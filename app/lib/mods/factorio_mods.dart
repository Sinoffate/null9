import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'mod_list.dart';
import 'mod_zip.dart';
import 'version_numbers.dart';

/// The mods that are turned on in Factorio's folder "mods", and the parts of the expansion
/// Space Age that are. Of several versions of a mod, it takes the one that the game would.
///
/// It only reads, and only `info.json` of each mod and the game's `mod-list.json`. Null if the
/// folder can't be read. Slow enough to run outside the main isolate.
ModList? readFactorioMods(
  String folder, {
  ModLimits limits = const ModLimits(),
}) {
  final found = readModFolder(
    folder,
    limits: limits,
    fileFor: (entry) => entry is Directory
        ? p.join(entry.path, 'info.json')
        : entry.path.toLowerCase().endsWith('.zip')
        ? entry.path
        : null,
    modsIn: (file) => [
      _mod(
        file.path.toLowerCase().endsWith('.zip')
            ? _infoIn(ModZip.read(file))
            : file.text(),
      ),
    ],
  );
  if (found == null) return null;

  final choices = _choicesIn(p.join(folder, _listName), limits);
  final mods = <String, Mod>{};
  for (final mod in found.mods) {
    final choice = choices?[mod.id];
    // A mod that is new in the folder is on.
    if (choice != null && !choice.isOn) continue;
    final other = mods[mod.id];
    if (other == null || _isBetter(mod, other, choice?.version)) {
      mods[mod.id] = mod;
    }
  }
  return ModList(
    mods: [
      ...mods.values,
      for (final MapEntry(key: id, value: name) in _expansion.entries)
        if ((choices?[id]?.isOn ?? false) && !mods.containsKey(id))
          ?Mod.from(id: id, name: name),
    ],
    unread: [...found.unread, if (choices == null) _listName],
    isComplete: found.isComplete,
  );
}

const _listName = 'mod-list.json';

/// They come with the game, and are not in the folder. Without them, a world with them
/// can't be joined.
const _expansion = {
  'elevated-rails': 'Elevated Rails',
  'quality': 'Quality',
  'space-age': 'Space Age',
};

/// A mod is in the only folder of its zip file, whatever that is called.
String _infoIn(ModZip zip) {
  final names = zip.names.where(RegExp(r'^[^/]+/info\.json$').hasMatch);
  if (names.length != 1) throw const ModFileException();
  return zip.text(names.single) ?? (throw const ModFileException());
}

Mod _mod(String info) {
  if (jsonDecode(info)
      case {'name': final String id, 'version': final String version} &&
          final Map<String, Object?> about) {
    final numbers = versionNumbers(version);
    final title = about['title'];
    final mod = numbers == null
        ? null
        : Mod.from(
            id: id,
            name: title is String ? title : null,
            // The game takes 1.01.0 and 1.1.0 for the same version.
            version: numbers.join('.'),
          );
    if (mod != null) return mod;
  }
  throw const ModFileException();
}

bool _isBetter(Mod mod, Mod other, String? chosen) {
  if (other.version == chosen) return false;
  if (mod.version == chosen) return true;
  return isNewer(
    versionNumbers(mod.version!)!,
    versionNumbers(other.version!)!,
  );
}

typedef _Choice = ({bool isOn, String? version});

/// What the person chose in the game, by mod. Empty if there is no such file, and null if it
/// is broken.
Map<String, _Choice>? _choicesIn(String path, ModLimits limits) {
  try {
    final text = readModText(path, limits);
    if (text == null) return const {};
    if (jsonDecode(text) case {'mods': final List<Object?> mods}) {
      final choices = <String, _Choice>{};
      for (final mod in mods) {
        if (mod case {'name': final String name, 'enabled': final bool isOn}) {
          // The same cleaning as for the mods themselves.
          final id = Mod.from(id: name)?.id;
          final version = switch (mod['version']) {
            final String version => versionNumbers(version)?.join('.'),
            _ => null,
          };
          if (id != null) choices[id] = (isOn: isOn, version: version);
        }
      }
      return choices;
    }
  } on ModFileException {
    // Told below.
  } on FormatException {
    // Told below.
  }
  return null;
}
