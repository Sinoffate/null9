import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../api/server_address.dart';
import '../call/call_key_library.dart';
import '../call/call_key_link.dart';
import '../direct_connection/direct_connection.dart';
import '../state/device_keys.dart';
import '../state/session.dart';
import 'direct_messages.dart';
import 'message_file.dart';
import 'synced_direct.dart';

/// Where the private messages of every account on this device are.
class DirectStorage {
  /// [keys] keeps what opens the files, and has to be the system's key store.
  DirectStorage(
    SecretStore keys, {
    this._folder = getApplicationSupportDirectory,
    this._loadLibrary = loadCallKeyLibrary,
  }) : _keys = DeviceKeys(keys);

  final DeviceKeys _keys;
  final Future<Directory> Function() _folder;
  final Future<void> Function() _loadLibrary;

  MessageFile _fileOf(ServerAddress server, String accountId) => MessageFile(
    server,
    accountId,
    _keys.of(server, accountId),
    folder: _folder,
  );

  /// The private messages of whoever is signed in. Null if this app keeps its device key
  /// nowhere, because each start would then be a new device.
  DirectMessages? open(Session session) => switch (session.deviceKey) {
    null => null,
    // The server now says that this is someone else, whose messages these are not.
    _ when session.account.id != session.signedInId => null,
    final deviceKey => SyncedDirect(
      api: session.api,
      account: session.account,
      file: _fileOf(session.address, session.account.id),
      deviceKey: deviceKey,
      makeDevice: (identity) async {
        // There may have been no call before.
        await _loadLibrary();
        return session.directDevice(identity);
      },
      knownDevices: session.knownDevices,
      nameOf: (userId) => switch (session.findMember(userId)) {
        null => null,
        final member => DirectPerson(
          id: userId,
          name: member.displayName,
          username: member.username,
        ),
      },
      news: session.directNews,
      reconnections: session.reconnections,
      ways: DirectConnections(session.address.host),
      isBlocked: (id) => session.whisperChoices?.blocked.contains(id) ?? false,
      blocks: session,
      onProblem: session.say,
    ),
  };

  /// Deletes what an account has here, its key first. For when the person signs out or
  /// deletes the account, also while private messages are turned off. Close the account's
  /// [DirectMessages] before. Answers whether nothing is left.
  Future<bool> erase(ServerAddress server, String accountId) =>
      _fileOf(server, accountId).erase();
}
