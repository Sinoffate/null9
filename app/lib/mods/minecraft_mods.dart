import 'dart:convert';

import 'mod_list.dart';
import 'mod_zip.dart';
import 'toml_tables.dart';

/// The mods in Minecraft's folder "mods", for Fabric, Quilt, NeoForge and Forge. Those that
/// say that they matter only for one's own game, or only on a server, are left out. Mods
/// that come inside of another one are not listed.
///
/// It only reads, and only the files with facts about a mod. Null if the folder can't be
/// read. Slow enough to run outside the main isolate.
ModList? readMinecraftMods(
  String folder, {
  ModLimits limits = const ModLimits(),
}) => readModFolder(
  folder,
  limits: limits,
  fileFor: (entry) =>
      entry.path.toLowerCase().endsWith('.jar') ? entry.path : null,
  modsIn: (file) => _modsIn(ModZip.read(file)),
);

/// A file for several loaders says the same for each, so the first one is enough.
List<Mod> _modsIn(ModZip zip) {
  if (zip.text('fabric.mod.json') case final text?) return _fabric(_json(text));
  if (zip.text('quilt.mod.json') case final text?) return _quilt(_json(text));
  final forge =
      zip.text('META-INF/neoforge.mods.toml') ?? zip.text('META-INF/mods.toml');
  if (forge != null) return _forge(forge, zip);
  if (zip.text('mcmod.info') case final text?) return _oldForge(_json(text));
  throw const ModFileException();
}

/// Fabric takes line breaks inside of texts, which JSON does not.
Object? _json(String text) =>
    jsonDecode(text.replaceAll(RegExp(r'[\x00-\x1F]'), ' '));

List<Mod> _fabric(Object? about) {
  if (about is! Map) throw const ModFileException();
  final mod = _mod(about['id'], about['name'], about['version']);
  return [if (!_isForOneSide(about['environment'])) mod];
}

List<Mod> _quilt(Object? about) {
  if (about case {'quilt_loader': final Map<String, Object?> loader}) {
    final name = switch (loader['metadata']) {
      {'name': final name} => name,
      _ => null,
    };
    final side = switch (about['minecraft']) {
      {'environment': final side} => side,
      _ => null,
    };
    final mod = _mod(loader['id'], name, loader['version']);
    return [if (!_isForOneSide(side)) mod];
  }
  throw const ModFileException();
}

bool _isForOneSide(Object? side) =>
    const {'client', 'server', 'dedicated_server'}.contains(side);

List<Mod> _forge(String text, ModZip zip) {
  const fromManifest = r'${file.jarVersion}';
  // Forge's words for mods that are only on one side.
  const oneSide = {'IGNORE_ALL_VERSION', 'IGNORE_SERVER_VERSION'};

  final tables = readTomlTables(text);
  final isForAll = tables.first.values['clientSideOnly'] != 'true';
  final mods = <Mod>[];
  for (final (:name, :values) in tables) {
    if (name != 'mods') continue;
    var version = values['version'];
    if (version != null && version.contains(fromManifest)) {
      version = version.replaceAll(fromManifest, _manifestVersion(zip) ?? '');
    }
    final mod = _mod(values['modId'], values['displayName'], version);
    if (isForAll && !oneSide.contains(values['displayTest'])) mods.add(mod);
  }
  return mods;
}

String? _manifestVersion(ModZip zip) =>
    RegExp(r'^Implementation-Version: *(.*)$', multiLine: true).firstMatch(
      // Long lines go on in the next one, after a space.
      (zip.text('META-INF/MANIFEST.MF') ?? '')
          .replaceAll(RegExp(r'\r\n?'), '\n')
          .replaceAll('\n ', ''),
    )?[1];

/// Forge for Minecraft 1.12 and older.
List<Mod> _oldForge(Object? about) => switch (about) {
  {'modList': final List<Object?> mods} || final List<Object?> mods => [
    for (final mod in mods)
      if (mod case {'modid': final id})
        _mod(id, mod['name'], mod['version'])
      else
        throw const ModFileException(),
  ],
  _ => throw const ModFileException(),
};

Mod _mod(Object? id, Object? name, Object? version) {
  final mod = id is! String
      ? null
      : Mod.from(
          id: id,
          name: name is String ? name : null,
          // Some builds forget to fill it in.
          version: version is String && !version.contains(r'${')
              ? version
              : null,
        );
  return mod ?? (throw const ModFileException());
}
