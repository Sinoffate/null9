import 'dart:io';

import 'mod_dll.dart';
import 'mod_list.dart';
import 'version_numbers.dart';

/// The mods for Valheim in BepInEx's folder "plugins" and the folders inside it. Of several
/// versions of a mod, it takes the newest, as BepInEx does. Other files for .NET, which mods
/// use, are not listed.
///
/// It only reads what each mod says about itself to BepInEx, and never runs it. Null if the
/// folder can't be read. Slow enough to run outside the main isolate.
ModList? readValheimMods(
  String folder, {
  ModLimits limits = const ModLimits(),
}) {
  if (!Directory(folder).existsSync()) return null;
  final (:files, :isAll) = findModFiles(folder, '.dll');
  final found = readModFiles(
    files,
    limits: limits,
    modsIn: (file) => [
      for (final (:id, :name, :version) in pluginsIn(file))
        Mod.from(id: id, name: name, version: version) ??
            (throw const ModFileException()),
    ],
  );
  final newest = <String, Mod>{};
  for (final mod in found.mods) {
    final other = newest[mod.id];
    if (other == null || _isNewer(mod, other)) newest[mod.id] = mod;
  }
  return ModList(
    mods: newest.values,
    unread: found.unread,
    isComplete: found.isComplete && isAll,
  );
}

bool _isNewer(Mod mod, Mod other) {
  final numbers = versionNumbers(mod.version ?? '');
  final others = versionNumbers(other.version ?? '');
  return numbers != null && (others == null || isNewer(numbers, others));
}
