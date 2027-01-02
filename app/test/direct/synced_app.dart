import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_key_link.dart';
import 'package:null9/call/keys/frb_generated.dart';
import 'package:null9/direct/direct_messages.dart';
import 'package:null9/direct/message_file.dart';
import 'package:null9/direct/synced_direct.dart';
import 'package:null9/state/known_devices.dart';

import '../fake_null9_api.dart';
import '../fake_secret_store.dart';
import 'fake_direct_server.dart';
import 'fake_ways.dart';

const ann = Account(
  id: '11111111-1111-4111-8111-111111111111',
  username: 'ann',
  displayName: 'Ann',
  isAdmin: false,
);
const tess = Account(
  id: '22222222-2222-4222-8222-222222222222',
  username: 'tess',
  displayName: 'Tess',
  isAdmin: false,
);
const bo = Account(
  id: '33333333-3333-4333-8333-333333333333',
  username: 'bo',
  displayName: 'Bo',
  isAdmin: false,
);

final _address = ServerAddress.parse('https://null9.example');

/// Loads the real library, which `flutter test` puts somewhere else than an app does.
Future<void> loadLibrary() => RustLib.init(
  externalLibrary: ExternalLibrary.open(
    Platform.isWindows
        ? r'build\native_assets\windows\null9_call_keys_bridge.dll'
        : 'build/native_assets/linux/libnull9_call_keys_bridge.so',
  ),
);

/// The requests of one device to the pretend server.
class DeviceApi extends FakeNull9Api {
  DeviceApi(this._server, this._device) {
    askDirect = (method, path, {body, query}) =>
        _server.ask(_device, method, path, body: body, query: query);
    sendDirect = (_, path, bytes) => _server.fill(_device, path, bytes);
  }

  final FakeDirectServer _server;
  final ServerDevice _device;

  @override
  Map<String, List<int>> get contents => _server.files;

  /// What happens while a file is on its way.
  void Function()? onFile;

  @override
  Future<void> uploadFile(
    String fileId,
    int size,
    Stream<List<int>> content,
  ) async {
    onFile?.call();
    if (!_device.isOnline) throw ApiException.offline;
    _server.log.add('${_device.sessionId} PUT /files/$fileId/content');
    await super.uploadFile(fileId, size, content);
    _server.takeFile(fileId, contents[fileId]!);
  }

  @override
  Future<Uint8List> readFile(String fileId, {required int limit}) async {
    onFile?.call();
    if (!_device.isOnline) throw ApiException.offline;
    return super.readFile(fileId, limit: limit);
  }

  @override
  Future<void> cancelFile(String fileId) async {
    if (!_device.isOnline) throw ApiException.offline;
    await super.cancelFile(fileId);
    _server.files.remove(fileId);
  }

  @override
  Future<String> sessionId() async => _device.sessionId;
}

/// What a device keeps when the app ends.
class Disk {
  Disk(this.folder);

  final Directory folder;

  /// Runs before the app gets its folder the next time.
  Future<void> Function()? beforeFolder;

  Future<Directory> open() async {
    final before = beforeFolder;
    beforeFolder = null;
    await before?.call();
    return folder;
  }

  final deviceKey = FakeSecretStore();
  final messageKey = FakeSecretStore();
  final known = FakeSecretStore();
}

/// The app on one device, with the real library and a real file.
class DirectApp {
  DirectApp._(this.server, this.account, this.device, this.disk) {
    server.devices[device.sessionId] = device;
    api = DeviceApi(server, device)..token = 'token of ${device.sessionId}';
    knownDevices = KnownDevices(disk.known);
    unawaited(knownDevices.open(_address, account));
    final devices = CallDevices(accountId: account.id, store: disk.deviceKey);
    direct = SyncedDirect(
      api: api,
      account: account,
      file: MessageFile(
        _address,
        account.id,
        disk.messageKey,
        folder: disk.open,
      ),
      deviceKey: disk.deviceKey,
      makeDevice: devices.forCall,
      knownDevices: knownDevices,
      nameOf: (id) => switch (_people[id]) {
        final one? => DirectPerson(
          id: id,
          name: one.displayName,
          username: one.username,
        ),
        null => null,
      },
      news: device.news.stream,
      reconnections: _reconnections.stream,
      onProblem: problems.add,
      onRetry: (error) {
        retries.add('$error');
        print('TRIAL retry ${DateTime.now()} $error');
      },
      ways: ways,
      isBlocked: blocked.contains,
      blocks: blocks,
      temporary: () async => disk.folder,
    );
    direct.arrivals.listen((one) => arrived.add(one.message.body));
    direct.cleared.listen(cleared.add);
  }

  /// Signs [account] in on a new device.
  static DirectApp signIn(
    FakeDirectServer server,
    Account account, {
    String name = 'A device',
  }) {
    final folder = Directory.systemTemp.createTempSync('null9-direct');
    addTearDown(() => folder.deleteSync(recursive: true));
    final app = DirectApp._(
      server,
      account,
      server.add(account.id, name: name),
      Disk(folder),
    );
    addTearDown(() => app.close());
    return app;
  }

  static final _people = {
    for (final one in [ann, tess, bo]) one.id: one,
  };

  final FakeDirectServer server;
  final Account account;
  final ServerDevice device;
  final Disk disk;
  late final DeviceApi api;
  late final KnownDevices knownDevices;
  late final SyncedDirect direct;
  final _reconnections = StreamController<void>.broadcast();
  final arrived = <String>[];
  final cleared = <String>[];
  final problems = <String>[];

  /// Why it had to try something again.
  final retries = <String>[];
  final ways = FakeWays();
  final blocked = <String>{};
  final blocks = ChangeNotifier();
  bool _isClosed = false;

  Future<void> close({bool erases = false}) async {
    if (_isClosed) return;
    _isClosed = true;
    await direct.close(erases: erases);
  }

  /// The app ends and starts again on the same device.
  Future<DirectApp> restart() async {
    await close();
    final app = DirectApp._(server, account, device, disk);
    addTearDown(() => app.close());
    return app;
  }

  void goOffline() => device.isOnline = false;

  void goOnline() {
    device.isOnline = true;
    _reconnections.add(null);
  }

  DirectChat chatWith(Account other) => direct.chatWith(other.id);

  Future<void> ready() => until(
    () => direct.access == DirectAccess.ready,
    'it is ready',
    () => '${direct.access}, tried again after $retries',
  );

  OwnDevice own(DirectApp other) => direct.ownDevices.firstWhere(
    (one) => one.sessionId == other.device.sessionId,
  );
}

extension Texts on DirectChat {
  List<String> get texts => [
    for (final one in entries)
      if (one is DirectMessage) one.body,
  ];

  DirectMessage message(String body) =>
      entries.whereType<DirectMessage>().firstWhere((one) => one.body == body);

  List<DirectNewsKind> get news => [
    for (final one in entries)
      if (one is DirectNews) one.kind,
  ];

  /// Waits until it shows exactly [texts].
  Future<void> shows(List<String> texts) => until(
    () => _same(this.texts, texts),
    'it shows $texts',
    () =>
        '${this.texts}, news $news, hold $hold, outgoing '
        '${[for (final one in outgoing) '${one.body} ${one.state}']}',
  );
}

bool _same(List<String> a, List<String> b) => a.join('\n') == b.join('\n');

/// Waits for something that takes real work, such as sealing and storing.
Future<void> until(
  bool Function() isSo,
  String what, [
  String Function()? now,
]) async {
  final watch = Stopwatch()..start();
  while (!isSo()) {
    if (watch.elapsed > const Duration(seconds: 15)) {
      fail('Waited in vain until $what. Now: ${now?.call()}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

/// Lets [next] in from [old], with the same code on both.
Future<void> approve(DirectApp old, DirectApp next) async {
  await until(
    () => next.direct.access == DirectAccess.notApproved,
    'the new device may ask',
  );
  await next.direct.askToBeApproved();
  await until(
    () => old.direct.ownDevices.any(
      (one) =>
          one.sessionId == next.device.sessionId &&
          one.state == OwnDeviceState.waiting,
    ),
    'the old device hears of it',
  );
  await old.direct.beginApproval(old.own(next));
  final code = old.direct.ownCode(old.own(next))!;
  await until(
    () => next.direct.ownCode(next.own(next)) != null,
    'the new device has a code',
  );
  expect(next.direct.ownCode(next.own(next)), code);
  expect(await next.direct.confirmOwnCode(next.own(next), seen: code), isTrue);
  expect(await old.direct.confirmOwnCode(old.own(next), seen: code), isTrue);
  await next.ready();
}

/// [from] writes first, and [to] accepts.
Future<(DirectChat, DirectChat)> talk(DirectApp from, DirectApp to) async {
  await from.ready();
  await to.ready();
  final there = from.chatWith(to.account);
  await there.open();
  there.send('Hello');
  await there.shows(['Hello']);
  await until(() => to.direct.chats.isNotEmpty, 'the conversation is there');
  final here = to.chatWith(from.account);
  await here.open();
  await here.shows(['Hello']);
  expect(here.state, DirectState.request);
  await here.accept();
  await until(() => here.state == DirectState.open, 'it is accepted');
  return (there, here);
}
