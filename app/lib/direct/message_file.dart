import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../api/models.dart';
import '../api/server_address.dart';
import '../call/call_key_link.dart';
import '../call/keys/api.dart';
import '../call/keys/messages.dart';

/// What happened to the history when it was opened.
enum HistoryLoss {
  /// The key store has lost the key, so nobody can read the file any more.
  keyLost,

  /// The file is damaged. It was put aside.
  damaged,
}

/// Where the private messages of one account are on this device: a sealed file, and its key
/// in the system's key store.
class MessageFile {
  MessageFile(
    ServerAddress server,
    String accountId,
    this._key, {
    this._folder = getApplicationSupportDirectory,
  }) : _name =
           // The address may have signs that a file name can't have.
           '${sha256.convert(utf8.encode(jsonEncode(['$server', accountId])))}';

  final SecretStore _key;
  final Future<Directory> Function() _folder;
  final String _name;

  Future<File> _file() async =>
      File(path.join((await _folder()).path, 'direct', '$_name.db'));

  /// Where the sealed files of messages are. Their keys are in the file above.
  Future<Directory> sealedFiles() async =>
      Directory(path.join((await _folder()).path, 'direct', '$_name.files'))
          .create(recursive: true);

  static File _damaged(File file) => File('${file.path}.damaged');

  /// Opens the file, or makes a new one. Throws a [SecretStoreException] if the key store
  /// can't be used now, and a [MessageError] if the file can't.
  Future<(MessageStore, HistoryLoss?)> open(CallDevice device) async {
    final file = await _file();
    await file.parent.create(recursive: true);
    HistoryLoss? loss;
    final secret = _read(await _key.load());
    var key = _keyIn(secret);
    if (key == null) {
      if (file.existsSync()) loss = HistoryLoss.keyLost;
      key = _newKey();
      // Kept first, or a crash could leave a file that nobody can open.
      await _key.save(jsonEncode({...secret, 'key': base64Encode(key)}));
      if (loss != null) await MessageStore.delete(path: file.path);
    }
    Future<MessageStore> open(List<int> key) =>
        MessageStore.open(path: file.path, key: key, device: device);
    try {
      return (await open(key), loss);
    } on MessageError catch (error) {
      if (error != MessageError.wrongKey) rethrow;
      final aside = _damaged(file);
      if (aside.existsSync()) await aside.delete();
      await file.rename(aside.path);
      // What a crash left beside it belongs to the old file.
      await MessageStore.delete(path: file.path);
      return (await open(key), HistoryLoss.damaged);
    } finally {
      key.fillRange(0, key.length, 0);
    }
  }

  /// What the key store has: the key, and which sign-in this device was last.
  static Json _read(String? saved) {
    try {
      if (jsonDecode(saved ?? '{}') case final Json secret) return secret;
    } on FormatException {
      // Damaged, which is the same as gone.
    }
    return const {};
  }

  static List<int>? _keyIn(Json secret) {
    if (secret['key'] case final String saved) {
      try {
        final key = base64Decode(saved);
        if (key.length == 32) return key;
      } on FormatException {
        // As above.
      }
    }
    return null;
  }

  /// The id of the sign-in that [token] stands for, if [keepSession] had it. So the history
  /// can be opened without asking the server. Null if the key store can't be used now.
  Future<String?> session(String token) async {
    try {
      final secret = _read(await _key.load());
      return secret['token'] == _short(token)
          ? secret['session'] as String?
          : null;
    } on SecretStoreException {
      return null;
    }
  }

  Future<void> keepSession(String token, String sessionId) async {
    final secret = _read(await _key.load());
    await _key.save(
      jsonEncode({...secret, 'token': _short(token), 'session': sessionId}),
    );
  }

  static String _short(String token) => '${sha256.convert(utf8.encode(token))}';

  static List<int> _newKey() {
    final random = Random.secure();
    return List.generate(32, (_) => random.nextInt(256));
  }

  /// Deletes everything of this account, its key first, so that a crash in between leaves
  /// nothing readable. Nobody may have the file open. Answers whether nothing is left.
  Future<bool> erase() async {
    var isGone = true;
    try {
      await _key.clear();
    } on SecretStoreException {
      isGone = false;
    }
    try {
      final folder = (await _file()).parent;
      if (!folder.existsSync()) return isGone;
      // Also a damaged one, and what a crash left. Without the library, which may not be
      // loaded when someone signs out.
      await for (final one in folder.list()) {
        if (path.basename(one.path).startsWith(_name)) {
          await one.delete(recursive: true);
        }
      }
    } on FileSystemException {
      return false;
    }
    return isGone;
  }
}
