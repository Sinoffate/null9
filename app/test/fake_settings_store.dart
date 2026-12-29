import 'dart:typed_data';

import 'package:null9/state/settings.dart';

class FakeSettingsStore implements SettingsStore {
  FakeSettingsStore([this.saved]);

  String? saved;
  bool isBroken = false;
  int saves = 0;

  /// The pictures of themes, by their ids.
  final pictures = <String, Uint8List>{};

  @override
  Future<String?> load() async => saved;

  @override
  Future<bool> save(String text) async {
    saves++;
    await null;
    if (!isBroken) saved = text;
    return !isBroken;
  }

  @override
  Future<Uint8List?> loadPicture(String id) async => pictures[id];

  @override
  Future<bool> savePicture(String id, Uint8List picture) async {
    if (!isBroken) pictures[id] = picture;
    return !isBroken;
  }

  @override
  Future<void> dropPicturesExcept(Set<String> ids) async =>
      pictures.removeWhere((id, _) => !ids.contains(id));
}
