import 'dart:async';

import 'package:null9/call/call_key_link.dart';

/// Keeps a secret in memory, like a key store that works or one that does not.
class FakeSecretStore implements SecretStore {
  String? saved;
  bool isBroken = false;

  /// Holds back saving until it completes.
  Completer<void>? hold;

  /// Holds back loading until it completes.
  Completer<void>? holdLoad;

  /// What was asked of it, in order.
  final log = <String>[];

  @override
  bool wasSaved = false;

  void _note(String what) {
    if (isBroken) throw const SecretStoreException();
    log.add(what);
  }

  @override
  Future<String?> load() async {
    _note('load');
    await holdLoad?.future;
    return saved;
  }

  @override
  Future<void> save(String secret) async {
    _note('save');
    await hold?.future;
    saved = secret;
    wasSaved = true;
  }

  @override
  Future<void> clear() async {
    _note('clear');
    saved = null;
    wasSaved = false;
  }
}
