import 'package:null9/state/session_store.dart';

class FakeSessionStore implements SessionStore {
  SavedSession? saved;
  bool isBroken = false;

  void _check() {
    if (isBroken) throw const SessionStoreException();
  }

  @override
  Future<SavedSession?> load() async {
    _check();
    return saved;
  }

  @override
  Future<void> save(SavedSession session) async {
    _check();
    saved = session;
  }

  @override
  Future<void> clear() async {
    _check();
    saved = null;
  }
}
