import 'package:null9/state/settings.dart';

class FakeSettingsStore implements SettingsStore {
  FakeSettingsStore([this.saved]);

  String? saved;
  bool isBroken = false;
  int saves = 0;

  @override
  Future<String?> load() async => saved;

  @override
  Future<bool> save(String text) async {
    saves++;
    await null;
    if (!isBroken) saved = text;
    return !isBroken;
  }
}
