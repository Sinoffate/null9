import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../call/call_key_link.dart';
import '../call/keys/api.dart';
import '../call/keys/messages.dart';
import '../direct_connection/direct_way.dart' show DirectWays;
import '../state/known_devices.dart';
import '../two_factor/models.dart';
import 'direct_api.dart';
import 'direct_files.dart';
import 'direct_links.dart';
import 'direct_messages.dart';
import 'history_copies.dart';
import 'line_sync.dart';
import 'locked_backup.dart';
import 'message_file.dart';
import 'sealed_files.dart';
import 'synced_chat.dart';

/// Private conversations: reads and writes them with the library, keeps them in the sealed
/// file, and exchanges what is sealed with the server. `docs/direct-messages.md` says how.
///
/// Nothing in here may be logged.
class SyncedDirect extends ChangeNotifier implements DirectMessages, LineHost {
  /// [account] is whoever is signed in, and [nameOf] finds the names of others, or null.
  /// [makeDevice] answers our device for an identity, with the key that [deviceKey] keeps.
  /// [news] is everything from the server about private messages. [reconnections] fires when
  /// a connection is back. [onProblem] gets what the person has to know. [ways] makes direct
  /// connections, and [isBlocked] says whom the person blocked. [blocks] fires when that may
  /// have changed.
  SyncedDirect({
    required Null9Api api,
    required this.account,
    required this._file,
    required this._deviceKey,
    required this._makeDevice,
    required KnownDevices knownDevices,
    required this._nameOf,
    required Stream<Json> news,
    required Stream<void> reconnections,
    required this._ways,
    required this._isBlocked,
    required this._blocks,
    void Function(String problem)? onProblem,
    Future<Directory> Function() temporary = getTemporaryDirectory,
  }) : _null9 = api,
       api = api.direct,
       _known = knownDevices,
       _onProblem = onProblem ?? ((_) {}),
       sealedFiles = SealedFiles(
         api,
         folder: _file.sealedFiles,
         temporary: temporary,
       ) {
    _listening = [news.listen(_onNews), reconnections.listen((_) => refresh())];
    _known.addListener(_onKnown);
    _blocks.addListener(_onBlocks);
    refresh();
  }

  final Account account;
  final Null9Api _null9;
  @override
  final DirectApi api;
  final MessageFile _file;
  final SecretStore _deviceKey;
  final Future<CallDevice> Function(String identity) _makeDevice;
  final KnownDevices _known;
  final DirectPerson? Function(String userId) _nameOf;
  final void Function(String problem) _onProblem;
  final DirectWays _ways;
  final bool Function(String userId) _isBlocked;
  final Listenable _blocks;
  final SealedFiles sealedFiles;
  late final files = DirectFiles(this, sealedFiles);
  late final _copies = HistoryCopies(this);
  late final _backup = LockedBackup(this, _null9);
  late final List<StreamSubscription<void>> _listening;

  @override
  String get me => account.id;

  MessageStore? _store;
  @override
  MessageStore get store => _store!;
  String _sessionId = '';
  String get ownIdentity => '$me:$_sessionId';

  DirectSettings? _settings;
  @override
  bool get isApproved => _settings?.state == 'approved';
  @override
  List<int> get serverKey =>
      (_settings ?? (throw ApiException.offline)).serverKey;

  bool _isClosed = false;
  @override
  bool get isClosed => _isClosed;

  DirectAccess _access = DirectAccess.loading;
  @override
  DirectAccess get access => _access;

  final Map<String, LineSync> _lines = {};
  final Map<String, SyncedChat> _chats = {};
  final List<SyncedChat> _unsent = [];

  /// The keys of files in messages that were on screen, by the id of the file.
  final Map<String, SealedFile> _sealed = {};

  final _arrivals = StreamController<DirectArrival>.broadcast();
  final _cleared = StreamController<String>.broadcast();
  final _random = Random();

  /// Everything that uses the file and may still be running.
  final Set<Future<void>> _work = {};

  @override
  Stream<DirectArrival> get arrivals => _arrivals.stream;
  @override
  Stream<String> get cleared => _cleared.stream;

  @override
  List<DirectChat> get chats {
    final all = [
      for (final chat in _chats.values)
        if (chat.isKnown) chat,
    ];
    final never = DateTime.fromMillisecondsSinceEpoch(0);
    return all..sort((a, b) {
      final byTime = (b.lastAt ?? never).compareTo(a.lastAt ?? never);
      return byTime != 0 ? byTime : a.key.compareTo(b.key);
    });
  }

  void _tell() {
    if (!_isClosed) notifyListeners();
  }

  void chatChanged() => _tell();

  // Work that goes on by itself.

  /// Runs [work] and keeps the file open until it is done. What goes wrong with the network
  /// is tried again later.
  void run(Future<void> Function() work) {
    if (_isClosed) return;
    late final Future<void> running;
    running = () async {
      try {
        await work();
      } on ApiException catch (error) {
        if (!isRefusal(error)) _tryLater();
      } on MessageError {
        // Nothing changed in the file. Perhaps the disk is full, or the server gave
        // something that can't be used.
        _tryLater(isConnected: _isConnected);
      } on SecretStoreException {
        // It may work again in a moment.
        _tryLater(isConnected: _isConnected);
      }
    }().whenComplete(() => _work.remove(running));
    _work.add(running);
  }

  /// The same for something that the person waits for.
  Future<T> _hold<T>(Future<T> Function() work) {
    if (_isClosed) return Future.error(_ended);
    final result = Future.sync(work);
    late final Future<void> running;
    running = result
        .then((_) {}, onError: (_) {})
        .whenComplete(() => _work.remove(running));
    _work.add(running);
    return result;
  }

  static const _ended = ApiException(
    ApiProblem.signedOut,
    'You are signed out.',
  );

  /// Runs something for the person, and says in words what went wrong.
  Future<T> act<T>(Future<T> Function() work) => _hold(() async {
    try {
      if (_store == null) {
        throw const ApiException(
          ApiProblem.offline,
          'Your private messages are not ready yet. Try again in a moment.',
        );
      }
      return await work();
    } on MessageError catch (error) {
      throw ApiException(ApiProblem.refused, switch (error) {
        MessageError.tooLarge => 'That is too long for one message.',
        MessageError.held || MessageError.onlyCodes => 'A device that nobody confirmed can read this conversation. Compare codes first.',
        MessageError.notApproved =>
          'Your other device has to let this one in first.',
        MessageError.onItsWay => 'That message is on its way already. You can delete it once it was sent.',
        MessageError.notInConversation =>
          'This device is not in that conversation now. Try again in a moment.',
        MessageError.failed =>
          'This device could not store that. Its disk may be full.',
        _ => 'That did not work. Try again.',
      });
    }
  });

  final Set<Timer> _timers = {};
  Timer? _retry;
  int _failures = 0;

  Timer? after(Duration wait, void Function() work) {
    if (_isClosed) return null;
    _timers.removeWhere((timer) => !timer.isActive);
    late final Timer timer;
    timer = Timer(wait, () {
      _timers.remove(timer);
      work();
    });
    _timers.add(timer);
    return timer;
  }

  /// Whether the server could be asked when that was last tried.
  bool get isConnected => _isConnected;
  bool _isConnected = true;

  void _setConnected(bool isConnected) {
    if (_isConnected == isConnected) return;
    _isConnected = isConnected;
    for (final chat in [..._chats.values, ..._unsent]) {
      chat.connectionChanged();
    }
  }

  void _tryLater({bool isConnected = false}) {
    if (_isClosed) return;
    _setConnected(isConnected);
    if (_retry?.isActive ?? false) return;
    final seconds = min(300, 5 << min(_failures++, 6));
    _retry = Timer(
      Duration(milliseconds: seconds * 1000 + _random.nextInt(seconds * 500)),
      refresh,
    );
  }

  // Coming to the state of the server.

  Future<void>? _refreshing;
  bool _refreshAgain = false;

  /// Asks the server for everything that may have changed.
  void refresh() {
    if (_isClosed) return;
    if (_refreshing != null) {
      _refreshAgain = true;
      return;
    }
    run(() async {
      final refreshing = _refreshing = _refresh();
      try {
        await refreshing;
      } finally {
        _refreshing = null;
        if (_refreshAgain) {
          _refreshAgain = false;
          refresh();
        }
      }
    });
  }

  Future<void> _refresh() async {
    if (_store == null) {
      final session = await _file.session(_null9.token ?? '');
      // What is stored can be read without a connection.
      if (session != null && await _open(session)) {
        _isSessionKept = true;
        if (await store.note(name: _wasApproved) != null) {
          _setAccess(DirectAccess.ready);
        }
      }
    }
    final settings = await api.settings();
    if (_isClosed) return;
    if (settings == null) return _setAccess(DirectAccess.notOnServer);
    _settings = settings;
    _tell();
    if (_store == null) {
      final session = await _null9.sessionId();
      if (!await _open(session)) return;
    }
    if (await _sendPackages(settings.packagesLeft)) {
      // The server knows this device only since it has key packages.
      _settings = await api.settings();
    }
    final unfinished = await _finishStarting();
    await _comeIn();
    if (_isClosed) return;
    await _loadConversations();
    _setConnected(true);
    // Last, because everything else works without it.
    if (!_isSessionKept) {
      await _file.keepSession(_null9.token ?? '', _sessionId);
      _isSessionKept = true;
    }
    if (unfinished != null) throw unfinished;
    _failures = 0;
  }

  /// Whether the history can be opened without a connection next time.
  bool _isSessionKept = false;

  /// Opens the file. Answers false if this device can't have private messages now.
  Future<bool> _open(String session) async {
    _sessionId = session;
    final CallDevice device;
    try {
      device = await _makeDevice(ownIdentity);
      // A key that is gone with the app would make this a new device each time.
      if (await _deviceKey.load() == null) throw const SecretStoreException();
    } on SecretStoreException {
      _setAccess(DirectAccess.noKeyStore);
      return false;
    }
    final MessageStore store;
    final HistoryLoss? loss;
    try {
      (store, loss) = await _file.open(device);
    } on SecretStoreException {
      _setAccess(DirectAccess.noKeyStore);
      return false;
    } finally {
      device.dispose();
    }
    if (_isClosed) {
      store.dispose();
      return false;
    }
    switch (loss) {
      case HistoryLoss.keyLost:
        _onProblem(
          "The key to your private messages is gone from the system's key store, so "
          'what was stored on this device can no longer be read. It starts empty.',
        );
      case HistoryLoss.damaged:
        _onProblem(
          'The file with your private messages on this device is damaged. It starts '
          'empty.',
        );
      case null:
    }
    await _hearKnown(store);
    _people.addAll(_readPeople(await store.note(name: _peopleNote)));
    _store = store;
    await _copies.open();
    await files.open();
    await _backup.open();
    for (final one in await store.conversations()) {
      if (one.kind == ConversationKind.own) continue;
      final note = await store.note(name: _conversationNote(one.id));
      if (note == null) continue;
      final line = _lineOf(
        one.id,
        ServerConversation.fromJson(jsonDecode(note) as Json),
      );
      await _chatOf(line).refresh();
    }
    return true;
  }

  Future<bool> _sendPackages(int left) async {
    final packages = await store.packages(left: left, now: nowMs());
    if (packages.packages.isEmpty && packages.lastResort == null) return false;
    await api.sendPackages(packages);
    await store.packagesKept();
    return true;
  }

  /// Makes this device one of the person's, if that needs nobody.
  Future<void> _comeIn() async {
    final settings = _settings!;
    final others = settings.devices.where(
      (one) => one.sessionId != _sessionId && one.state == 'approved',
    );
    switch (settings.state) {
      case 'approved':
        await store.setNote(name: _wasApproved, text: 'yes');
        _setAccess(DirectAccess.ready);
      case 'waiting':
        _setAccess(DirectAccess.waiting);
      case _ when others.isEmpty:
        await _startOwn();
        _settings = await api.settings();
        _setAccess(isApproved ? DirectAccess.ready : DirectAccess.notApproved);
      // The others know its key, so nobody has to do anything.
      case _ when await store.note(name: _wasApproved) != null:
        await api.askToBeApproved();
        _setAccess(DirectAccess.waiting);
      case _:
        _setAccess(DirectAccess.notApproved);
    }
  }

  static const _wasApproved = 'was_approved';

  void _setAccess(DirectAccess access) {
    if (_access == access) return;
    _access = access;
    _tell();
  }

  Future<void>? _starting;

  @override
  Future<T> alone<T>(Future<T> Function() work) {
    final before = _starting;
    final result = before == null ? work() : before.then((_) => work());
    _starting = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<void> _startOwn({String? password, Proof? proof}) => alone(() async {
    final group = await store.start(
      kind: ConversationKind.own,
      devices: const [],
      serverKey: serverKey,
    );
    await store.setNote(name: startingNote(group.nonce), text: _own);
    try {
      await _finishOwn(group, password: password, proof: proof);
    } on ApiException catch (error) {
      if (!isRefusal(error)) rethrow;
      await _forgetStart(group);
      // Another device was faster, and now has to let this one in.
      if (error.problem == ApiProblem.conflict && password == null) return;
      rethrow;
    }
  });

  static const _own = 'own';

  Future<void> _finishOwn(
    StartedGroup group, {
    String? password,
    Proof? proof,
  }) async {
    final made = await api.start(group, password: password, proof: proof);
    await store.started(
      nonce: group.nonce,
      conversation: made.id,
      groupId: made.groupId ?? '',
      before: 0,
      now: nowMs(),
    );
    await _forgetOldOwn(made.id);
    await store.setNote(name: startingNote(group.nonce));
    _lineOf(made.id, made);
  }

  /// After starting over there is another own group.
  Future<void> _forgetOldOwn(String now) async {
    for (final one in await store.conversations()) {
      if (one.kind != ConversationKind.own || one.id == now) continue;
      _lines.remove(one.id);
      await store.forget(conversation: one.id);
    }
  }

  Future<void> _forgetStart(StartedGroup group) async {
    await store.neverStarted(nonce: group.nonce);
    await store.setNote(name: startingNote(group.nonce));
    await _keepNew(group.nonce, null);
  }

  /// Sends new groups again that the server hasn't answered for, because the app ended or the
  /// connection broke. Then writes what they were started for. One that fails keeps neither
  /// the others nor the rest away. Answers why one has to be tried again, or null.
  Future<MessageError?> _finishStarting() async {
    MessageError? unfinished;
    await alone(() async {
      for (final group in await store.unanswered()) {
        final what = await store.note(name: startingNote(group.nonce));
        try {
          switch (what) {
            case null:
              await store.neverStarted(nonce: group.nonce);
            case _own:
              await _finishOwn(group);
            case _new:
              await _sendNew(group);
            default:
              await _lineOf(what).finishStartingAgain(group);
          }
        } on ApiException catch (error) {
          if (!isRefusal(error)) rethrow;
          await _forgetStart(group);
        } on MessageError catch (error) {
          unfinished = error;
        }
      }
    });
    for (final nonce in [...(await _readNew()).keys]) {
      if (_unsent.any((chat) => chat.startedWith == nonce)) continue;
      try {
        await _fill(nonce, null);
      } on ApiException catch (error) {
        if (!isRefusal(error)) rethrow;
      } on MessageError catch (error) {
        unfinished = error;
      }
    }
    return unfinished;
  }

  static const _new = 'new';
  static const _newNote = 'new_conversations';

  /// The conversations that this app is making, by the nonce of their group, with what the
  /// person wrote so far.
  Future<Json> _readNew() async =>
      jsonDecode(await store.note(name: _newNote) ?? '{}') as Json;

  Future<void> _keepNew(String nonce, Json? what) async {
    final all = await _readNew();
    what == null ? all.remove(nonce) : all[nonce] = what;
    await store.setNote(
      name: _newNote,
      text: all.isEmpty ? null : jsonEncode(all),
    );
  }

  Future<void> _loadConversations() async {
    _dropped.clear();
    final all = await api.conversations();
    if (_isClosed) return;
    final own = _settings!.ownConversation;
    for (final one in all) {
      // The answer may be older than that.
      if (_dropped.contains(one.id)) continue;
      final line = _lineOf(one.id);
      final before = line.server;
      line
        ..server = one
        ..isGone = false
        ..isDirty = false;
      if (one.kind == ConversationKind.own) continue;
      await heard(line, before);
    }
    final there = {for (final one in all) one.id};
    for (final line in [..._lines.values]) {
      if (there.contains(line.id) || line.isGone) continue;
      line.isGone = true;
      if (line.id != own) await heard(line, line.server);
    }
    // The own conversation says which devices count, so it comes first.
    final ownLine = _lines[own];
    if (ownLine != null && !ownLine.isGone) await ownLine.sync();
    var isComplete = true;
    final rest = [
      for (final line in _lines.values)
        if (line != ownLine && !line.isGone) line,
    ].iterator;
    Future<void> work() async {
      while (rest.moveNext() && !_isClosed) {
        final line = rest.current;
        try {
          await line.sync();
        } on ApiException catch (error) {
          isComplete = false;
          if (!isRefusal(error)) rethrow;
        } on MessageError {
          isComplete = false;
        }
      }
    }

    await Future.wait([for (var i = 0; i < 4; i++) work()]);
    if (_isClosed) return;
    if (isComplete) await store.forgetOldPackages(now: nowMs());
    for (final chat in [..._chats.values, ..._unsent]) {
      chat.writeOut();
    }
    await _deleteUnwanted();
    // Changes that nobody made while this app was closed.
    for (final line in _lines.values) {
      if (!line.isGone && !_isTidied) {
        later(line, Duration(seconds: 5 + _random.nextInt(26)), tidy: true);
      }
    }
    _isTidied = true;
    // After every line, because a welcome that came before the copy may still wait.
    run(_takeCopies);
    run(_copies.files.goOn);
    files.lookAgain();
    run(_backup.update);
  }

  Future<void> _takeCopies() async {
    await _copies.take();
    await _copies.files.take();
  }

  /// Whether every line was read since the app started.
  bool get isCaughtUp => _isTidied;
  bool _isTidied = false;

  // News from the server.

  void _onNews(Json news) {
    if (_store == null) return refresh();
    switch (news) {
      case {'type': 'direct_entry', 'conversation_id': final String id}:
        final line = _lines[id];
        if (line == null) return refresh();
        try {
          line.push(DirectApi.readEntry(news['entry'] as Json));
        } on Object {
          // Then it is fetched, which says what is wrong with it.
        }
        run(line.sync);
      case {
        'type': 'direct_signal',
        'conversation_id': final String id,
        'from': final String from,
        'connection': final String connection,
        'data': final String data,
      }:
        _lines[id]?.links.hear(from, connection, data);
      case {'type': 'direct_changed', 'conversation_id': final String id}:
        if (id == _settings?.ownConversation || !_lines.containsKey(id)) {
          return refresh();
        }
        final line = _lines[id]!
          ..isDirty = true
          ..trouble = null;
        run(line.sync);
      case {
        'type': 'direct_read',
        'conversation_id': final String id,
        'number': final int number,
      }:
        run(() => _wasRead(id, number));
      case {'type': 'direct_started_over', 'session_id': final String id}:
        _startedOver.add(id);
        refresh();
      case {'type': 'direct', 'conversations': final List<Object?> all}:
        for (final one in all) {
          if (one case {'id': final String id, 'last_number': final int last}) {
            _lines[id]?.lastHeard = last;
          }
        }
        refresh();
      case {'type': 'direct_file', 'file_id': final String id}:
        files.arrived(id);
      case {'type': 'direct_device'}:
        refresh();
    }
  }

  // What the lines say.

  LineSync _lineOf(String id, [ServerConversation? server]) {
    final line = _lines[id] ??= LineSync(this, id);
    line.server ??= server;
    return line;
  }

  SyncedChat _chatOf(LineSync line) =>
      _chats[line.id] ??= SyncedChat.of(this, line);

  static String _conversationNote(String id) => 'conversation:$id';

  @override
  Future<void> heard(LineSync line, ServerConversation? before) async {
    final server = line.server;
    if (server == null || server.kind == ConversationKind.own) return;
    if (!_isHere(line)) return;
    if (line.isGone) {
      if (server.kind == ConversationKind.group) {
        await store.setNote(name: goneNote(line.id), text: 'yes');
      }
      _cleared.add(line.id);
      final stored = await store.conversation(conversation: line.id);
      if (stored == null || _forgets.remove(line.id)) return _drop(line);
      return _isHere(line) ? _chatOf(line).refresh() : null;
    }
    if (before == null || jsonEncode(before.json) != jsonEncode(server.json)) {
      await store.setNote(
        name: _conversationNote(server.id),
        text: jsonEncode(server.json),
      );
      if (!_isHere(line)) {
        return store.setNote(name: _conversationNote(server.id));
      }
      if (before?.runBy case final old? when server.runBy != old) {
        if (server.runBy case final now?
            when await store.number(conversation: line.id) != null) {
          await store.addRunsGroup(
            conversation: line.id,
            userId: now,
            now: nowMs(),
          );
        }
      }
    }
    // The person may have accepted it now.
    if (before?.state != server.state) run(files.look);
    await _allowLinks(line);
    await _wasRead(line.id, server.read);
    if (_isHere(line)) await _chatOf(line).refresh();
  }

  /// Those whose messages go with them when the person leaves.
  final Set<String> _forgets = {};

  /// Those that went since the server was last asked for all of them.
  final Set<String> _dropped = {};

  /// Whether [line] is still one of the conversations here.
  bool _isHere(LineSync line) => identical(_lines[line.id], line);

  Future<void> _drop(LineSync line) async {
    _dropped.add(line.id);
    line.links.close();
    if (_lines.remove(line.id) == null) return;
    final chat = _chats.remove(line.id);
    await store.forget(conversation: line.id);
    await store.setNote(name: _conversationNote(line.id));
    _lookLater();
    chat?.wasDropped();
    _tell();
  }

  // Direct connections.

  @override
  DirectLinks linksOf(LineSync line) => DirectLinks(
    me: _sessionId,
    ways: _ways,
    signal: (to, connection, data) =>
        api.signal(line.id, to: to, connection: connection, data: data),
    look: () => _hold(() => _lookAtLinks(line)),
    onArrived: () => run(line.sync),
    pieceOf: (id, offset, most) => files.pieceOf(line, id, offset, most),
  );

  @override
  Future<void> bringFiles(List<String> ids) => files.upload(ids);

  LineSync? lineOf(String? conversation) => _lines[conversation];

  void showAgain(String? conversation) {
    if (_chats[conversation] case final chat?) run(chat.refresh);
  }

  /// Whether files from the device [from] may come without the person asking for them.
  bool takesFilesFrom(String conversation, String from) {
    final line = _lines[conversation];
    return line != null &&
        !line.isGone &&
        line.server?.state == 'open' &&
        !_isBlocked(from.split(':').first);
  }

  /// Asks the server again, because it doesn't tell of each change.
  Future<void> _lookAtLinks(LineSync line) async {
    if (_settings?.connectDirectly != true || _store == null) {
      return line.links.allow(const {});
    }
    final before = line.server;
    final now = await api.conversation(line.id);
    if (now == null || !_isHere(line)) return line.links.allow(const {});
    line.server = now;
    await heard(line, before);
    await _allowLinks(line);
  }

  /// Says with which devices [line] may connect directly: those that are in its group now, if
  /// both people accepted each other and want it, and the person knows all of the devices.
  Future<void> _allowLinks(LineSync line) async {
    final server = line.server;
    final other = server?.otherThan(me);
    Future<Set<String>> sessions() async {
      if (_settings?.connectDirectly != true ||
          line.isGone ||
          other == null ||
          _isBlocked(other) ||
          server!.state != 'open' ||
          !server.isDirect) {
        return const {};
      }
      final stored = await store.conversation(conversation: line.id);
      if (stored?.state != ConversationState.open) return const {};
      final members = await store.members(conversation: line.id);
      return members.any(SyncedChat.isUnknown)
          ? const {}
          : {for (final one in members) one.identity.split(':').last};
    }

    final Set<String> all;
    try {
      all = await sessions();
    } on MessageError {
      // This device is not in the group now.
      return line.links.allow(const {});
    }
    // The person may have blocked them meanwhile.
    line.links.allow(
      other != null && _isBlocked(other) || _settings?.connectDirectly != true
          ? const {}
          : all,
    );
  }

  void _allowAllLinks() {
    for (final line in _lines.values) {
      if (_settings?.connectDirectly != true ||
          _isBlocked(line.server?.otherThan(me) ?? '')) {
        // At once, because the other device could go on reading the address.
        line.links.allow(const {});
      } else if (_store != null) {
        run(() => _allowLinks(line));
      }
    }
  }

  Set<String> _blockedBefore = const {};

  void _onBlocks() {
    final now = {
      for (final line in _lines.values)
        if (line.server?.otherThan(me) case final other? when _isBlocked(other))
          other,
    };
    if (setEquals(now, _blockedBefore)) return;
    _blockedBefore = now;
    _allowAllLinks();
  }

  @override
  bool get asksToConnect =>
      _settings != null &&
      _settings!.knowsDirect &&
      _settings!.connectDirectly == null;

  @override
  bool? get connectDirectly => switch (_settings) {
    final settings? when settings.knowsDirect =>
      settings.connectDirectly ?? false,
    _ => null,
  };

  @override
  Future<void> setConnectDirectly(bool isOn) => act(() async {
    await api.setConnectDirectly(isOn);
    _settings = await api.settings();
    _allowAllLinks();
    _tell();
  });

  @override
  Future<void> received(LineSync line, List<LineEvent> events) async {
    if (!_isHere(line)) return;
    if (events.any(
      (one) => switch (one.kind) {
        LineEventKind.arrived || LineEventKind.sent => false,
        _ => true,
      },
    )) {
      await _allowLinks(line);
    }
    final isOwn = line.server?.kind == ConversationKind.own;
    final chat = isOwn ? null : _chatOf(line);
    // What came while the app was closed is no news.
    final notifies = chat != null && _isTidied;
    for (final event in events) {
      switch (event.kind) {
        case LineEventKind.arrived:
          line.trouble = null;
          final id = event.messageId;
          if (!notifies || id == null) continue;
          final message = await store.message(
            conversation: line.id,
            message: id,
          );
          if (message == null) continue;
          if (message.text.files.isNotEmpty) run(files.look);
          _arrivals.add(DirectArrival(chat, chat.readMessage(message)));
        case LineEventKind.revoked:
          await _forgetVerified(event.userId!, event.deviceKeys);
        case LineEventKind.sent:
          final id = event.messageId;
          if (chat == null || id == null || !files.hasOwn) continue;
          final message = await store.message(
            conversation: line.id,
            message: id,
          );
          if (message == null) continue;
          run(() => files.handOver(line, message.text.files));
        case LineEventKind.quiet:
          // It may have deleted a message with files.
          _lookLater();
        case LineEventKind.notPrivate:
        case LineEventKind.changed:
        case LineEventKind.erased:
        case LineEventKind.stopped:
        case LineEventKind.out:
      }
    }
    if (chat != null) return chat.refresh();
    // Another device may be trusted now, or not any more.
    if (events.isNotEmpty) await _refreshOwn();
    // This takes in a copy of the history, once every line was read.
    if (_isTidied && (await store.copies(own: line.id)).isNotEmpty) refresh();
    if (_isTidied) run(_copies.files.take);
    // Another device may have turned the backup on or off, or made a new code.
    if (events.isNotEmpty) _backup.hasChanged();
    for (final chat in _chats.values) {
      run(chat.refresh);
    }
  }

  bool _looksLater = false;

  void _lookLater() {
    if (_looksLater) return;
    _looksLater = true;
    after(const Duration(seconds: 5), () {
      _looksLater = false;
      run(files.look);
    });
  }

  @override
  void changed(LineSync line) {
    if (line.server?.kind == ConversationKind.own) {
      run(_refreshOwn);
    } else if (_chats[line.id] case final chat?) {
      run(chat.refresh);
    }
  }

  @override
  void later(LineSync line, Duration wait, {bool tidy = false}) =>
      after(wait, () => run(() => line.sync(tidy: tidy)));

  Future<void> _wasRead(String id, int number) async {
    if (await store.number(conversation: id) == null) return;
    Future<int> unread() async =>
        (await store.conversation(conversation: id))?.unread ?? 0;
    final before = await unread();
    await store.setRead(conversation: id, number: number);
    if (before > 0 && await unread() == 0) _cleared.add(id);
    await _chats[id]?.refresh();
  }

  // People.

  static const _peopleNote = 'people';
  final Map<String, DirectPerson> _people = {};

  static Map<String, DirectPerson> _readPeople(String? note) => {
    for (final MapEntry(key: id, value: names)
        in (jsonDecode(note ?? '{}') as Json).entries)
      if (names case [final String name, final String username])
        id: DirectPerson(id: id, name: name, username: username),
  };

  /// The names that the server gives someone now, or the last ones that it gave.
  DirectPerson personOf(String id) {
    if (id == me) {
      return DirectPerson(
        id: id,
        name: account.displayName,
        username: account.username,
      );
    }
    final old = _people[id];
    final now = _nameOf(id);
    if (now == null) {
      return old ?? DirectPerson(id: id, name: 'Someone', username: '');
    }
    if (old?.name != now.name || old?.username != now.username) {
      _people[id] = now;
      if (_store != null) run(_savePeople);
    }
    return now;
  }

  Future<void> _savePeople() => store.setNote(
    name: _peopleNote,
    text: jsonEncode({
      for (final one in _people.values) one.id: [one.name, one.username],
    }),
  );

  // Whom the person verified, in calls and here.

  String? _lastKnown;

  void _onKnown() {
    if (_store case final store?) {
      run(() async {
        if (!await _hearKnown(store)) return;
        for (final chat in [..._chats.values]) {
          await chat.refresh();
          run(chat.line!.sync);
        }
      });
    }
  }

  /// Answers whether anything changed. While the list can't be read, the file goes by what it
  /// knows from before.
  Future<bool> _hearKnown(MessageStore store) async {
    if (!_known.isOpen || !_known.isReadable) return false;
    final all = [
      for (final one in _known.verified)
        if (one.userId != me) one,
    ];
    final now = [for (final one in all) '${one.userId} ${one.deviceKey}']
        .join('\n');
    if (now == _lastKnown) return false;
    await store.setVerified(
      all: [
        for (final one in all)
          VerifiedKey(
            userId: one.userId,
            deviceKey: base64Decode(one.deviceKey),
          ),
      ],
    );
    _lastKnown = now;
    return true;
  }

  /// A person says that these keys of theirs are lost, so they don't count in calls either.
  Future<void> _forgetVerified(String userId, List<Uint8List> keys) async {
    for (final key in keys) {
      final found = _known.verifiedAs(userId, base64Encode(key));
      if (found != null) await _known.remove(found);
    }
  }

  Future<void> noteVerified(DirectPerson person, String deviceKey) =>
      _known.verify(
        userId: person.id,
        deviceKey: deviceKey,
        name: person.name,
        username: person.username,
      );

  // The person's own devices.

  final Set<String> _startedOver = {};

  /// The device that let this one in, as the welcome was signed.
  String? _letInBy;
  static const _letInByNote = 'let_in_by';

  /// The codes that can be compared now, by the session of the other device.
  Map<String, String> _ownCodes = const {};
  Map<String, ConversationMember> _ownMembers = const {};

  LineSync? get ownLine => _lines[_settings?.ownConversation];

  @override
  Future<void> letIn(String identity) =>
      store.setNote(name: _letInByNote, text: _letInBy = identity);

  Future<void> _refreshOwn() async {
    final own = ownLine;
    if (own == null) return;
    final members = <String, ConversationMember>{};
    final codes = <String, String>{};
    try {
      _letInBy ??= await store.note(name: _letInByNote);
      for (final one in await store.members(conversation: own.id)) {
        members[one.identity.split(':').last] = one;
        if (one.standing == DeviceStanding.ownUnknown) {
          codes[one.identity.split(':').last] = await codeWith(
            own.id,
            one.identity,
          );
        }
      }
    } on MessageError {
      // This device is not in the group now.
    }
    _ownMembers = members;
    _ownCodes = codes;
    await _nameOwn();
    _tell();
    if (isApproved && codes.length < members.length - 1) {
      run(_approveKnown);
    }
  }

  Future<String> codeWith(String conversation, String identity) async {
    final code = await store.code(conversation: conversation, other: identity);
    return code.map((group) => '$group'.padLeft(5, '0')).join(' ');
  }

  /// The names of the person's devices, also of those whose sign-in has ended.
  Map<String, String> _ownNames = const {};
  static const _ownNamesNote = 'own_devices';

  Future<void> _nameOwn() async {
    final before = (jsonDecode(
      await store.note(name: _ownNamesNote) ?? '{}',
    ) as Json).cast<String, String>();
    final now = {
      for (final MapEntry(:key, :value) in before.entries)
        if (_ownMembers.containsKey(key)) key: value,
      for (final one in _settings?.devices ?? const <ServerDevice>[])
        one.sessionId: one.name,
    };
    _ownNames = now;
    if (!mapEquals(before, now)) {
      await store.setNote(name: _ownNamesNote, text: jsonEncode(now));
    }
  }

  /// Whether the person approved that device of theirs, as far as this one knows itself.
  bool isOwn(String sessionId) =>
      _ownMembers[sessionId]?.standing == DeviceStanding.own;

  @override
  List<OwnDevice> get ownDevices {
    final settings = _settings;
    if (settings == null || _store == null) return const [];
    OwnDevice read(ServerDevice one) {
      final isThis = one.sessionId == _sessionId;
      return OwnDevice(
        sessionId: one.sessionId,
        name: one.name,
        isThis: isThis,
        startedOver: _startedOver.contains(one.sessionId),
        state: switch (one.state) {
          'approved' when isThis || isOwn(one.sessionId) =>
            OwnDeviceState.approved,
          // The server's word is not enough.
          'approved' || 'new' => OwnDeviceState.isNew,
          _ when isThis => OwnDeviceState.waiting,
          _ when _ownCodes.containsKey(one.sessionId) =>
            OwnDeviceState.comparing,
          _ => OwnDeviceState.waiting,
        },
      );
    }

    final there = {for (final one in settings.devices) one.sessionId};
    return [
      ...settings.devices.map(read).where((one) => one.isThis),
      ...settings.devices.map(read).where((one) => !one.isThis),
      for (final MapEntry(key: id, value: one) in _ownMembers.entries)
        if (!there.contains(id) && one.standing == DeviceStanding.own)
          OwnDevice(
            sessionId: id,
            name: _ownNames[id] ?? 'A device',
            state: OwnDeviceState.ended,
          ),
    ];
  }

  String nameOfOwn(String sessionId) => _ownNames[sessionId] ?? 'A device';

  @override
  Future<void> askToBeApproved() => act(() async {
    await api.askToBeApproved();
    refresh();
    _setAccess(DirectAccess.waiting);
  });

  @override
  Future<void> beginApproval(OwnDevice device) => act(() async {
    final own = ownLine;
    if (own == null || !await own.letIn(device.sessionId)) {
      throw const ApiException(
        ApiProblem.notFound,
        'That device does not wait any more. Try again on it.',
      );
    }
    await _refreshOwn();
  });

  /// Whose code this device compares when the person looks at [device].
  String? _otherSide(OwnDevice device) => device.isThis
      ? (isApproved ? null : _letInBy?.split(':').last)
      : device.sessionId;

  @override
  String? ownCode(OwnDevice device) => _ownCodes[_otherSide(device)];

  @override
  Future<bool> confirmOwnCode(OwnDevice device, {required String seen}) =>
      act(() async {
        final own = ownLine;
        final other = _ownMembers[_otherSide(device)];
        if (own == null || other == null) return false;
        if (await codeWith(own.id, other.identity) != seen) {
          await _refreshOwn();
          return false;
        }
        await store.compared(
          conversation: own.id,
          other: other.identity,
          deviceKey: other.deviceKey,
        );
        await _refreshOwn();
        if (isApproved) {
          await _approveKnown();
          await _copies.offer(device.sessionId);
        }
        return true;
      });

  final Set<String> _vouched = {};

  /// Tells everyone about devices that the person confirmed, or had confirmed before. Goes on
  /// where a crash or a lost connection ended it.
  Future<void> _approveKnown() async {
    final own = ownLine;
    if (own == null) return;
    var isApproved = false;
    for (final one in _settings!.devices) {
      final member = _ownMembers[one.sessionId];
      if (one.state != 'waiting' ||
          member?.standing != DeviceStanding.own ||
          !_vouched.add(one.sessionId)) {
        continue;
      }
      try {
        await store.approve(own: own.id, other: member!.identity, now: nowMs());
        // The device itself has to hear it first.
        await own.sync();
        await api.approve(one.sessionId);
        isApproved = true;
      } on Object {
        _vouched.remove(one.sessionId);
        rethrow;
      }
    }
    if (isApproved) refresh();
  }

  @override
  Future<List<OwnDevice>> endDevice(OwnDevice device) => act(() async {
    final session = device.sessionId;
    final member = _ownMembers[session];
    await api.endSession(session);
    final own = ownLine;
    var letIn = const <Uint8List>[];
    if (own != null && member?.standing == DeviceStanding.own) {
      var isBehind = false;
      try {
        // What it did rightly until now still counts.
        await own.sync();
        await store.caughtUp(conversation: own.id, last: own.lastHeard);
      } on ApiException {
        isBehind = true;
      } on MessageError {
        isBehind = true;
      }
      letIn = await store.revoke(
        own: own.id,
        deviceKey: member!.deviceKey,
        now: nowMs(),
        evenIfBehind: isBehind,
      );
    }
    for (final line in _lines.values) {
      try {
        final members = await store.members(conversation: line.id);
        if (members.any((one) => one.identity == '$me:$session')) {
          await store.removeOwn(conversation: line.id, sessionIds: [session]);
        }
      } on MessageError {
        // This device can't change that one. The server ends it there too.
      }
      if (!line.isGone) run(line.sync);
    }
    _settings = await api.settings();
    await _refreshOwn();
    _backup.hasChanged();
    final keys = {for (final key in letIn) base64Encode(key)};
    final sessions = {
      for (final MapEntry(:key, :value) in _ownMembers.entries)
        if (keys.contains(base64Encode(value.deviceKey))) key,
    };
    return [
      for (final one in ownDevices)
        if (sessions.contains(one.sessionId)) one,
    ];
  });

  @override
  List<DirectCopy> get copies => _store == null ? const [] : _copies.all;

  @override
  Future<({int files, int size})> filesToCopy() => act(() async {
    final all = await _copies.files.here();
    return (files: all.length, size: all.fold(0, (sum, one) => sum + one.size));
  });

  @override
  Future<void> copyTo(OwnDevice device, {bool withFiles = false}) =>
      act(() => _copies.send(device, withFiles: withFiles));

  @override
  Future<void> closeCopy(DirectCopy copy) => act(() => _copies.close(copy));

  @override
  DirectBackup get backup => _backup.now;

  @override
  NewBackupCode makeBackupCode() => ShownBackupCode();

  @override
  Future<void> turnOnBackup(NewBackupCode code) =>
      act(() => _backup.turnOn(code as ShownBackupCode));

  @override
  Future<DirectRestored> restoreBackup({String? typed}) =>
      act(() => _backup.restore(typed));

  @override
  Future<void> deleteBackup() => act(_backup.delete);

  @override
  Future<void> putOffBackup() => act(_backup.putOff);

  /// Shows what came with a copy. The server has nothing about a conversation that ended
  /// before this device was there, so what is known about it comes from the copy too.
  Future<void> showCopied() async {
    for (final one in await store.conversations()) {
      if (one.kind == ConversationKind.own) continue;
      if (!_lines.containsKey(one.id)) {
        final ended = await _endedOne(one);
        await store.setNote(
          name: _conversationNote(one.id),
          text: jsonEncode(ended.json),
        );
        _lineOf(one.id, ended)
          ..isGone = true
          ..isDirty = false;
      }
      await _chatOf(_lines[one.id]!).refresh();
    }
    files.lookAgain();
    _tell();
  }

  Future<ServerConversation> _endedOne(StoredConversation one) async {
    final page = await store.entries(conversation: one.id, most: 1000);
    return ServerConversation.fromJson({
      'id': one.id,
      'kind': one.kind.name,
      'people': [
        ...{
          me,
          ...one.people,
          for (final entry in page.entries)
            ?entry.message?.from.split(':').first,
        },
      ],
      'run_by': null,
      'state': 'closed',
      'group_id': null,
      'last_number': 0,
      'read': 0,
      'level': 'all',
      'waiting': <Object>[],
      'needs_group': false,
    });
  }

  @override
  Future<void> startOver({required String password, Proof? proof}) =>
      act(() async {
        await _startOwn(password: password, proof: proof);
        await _backup.startOver();
        _letInBy = null;
        await store.setNote(name: _letInByNote);
        refresh();
      });

  @override
  WhoMayWrite get whoMayWrite => switch (_settings?.whoMayWrite) {
    'everyone' => WhoMayWrite.everyone,
    'nobody' => WhoMayWrite.nobodyNew,
    _ => WhoMayWrite.accepted,
  };

  @override
  Future<void> setWhoMayWrite(WhoMayWrite choice) => act(() async {
    await api.setWhoMayWrite(switch (choice) {
      WhoMayWrite.accepted => 'ask',
      WhoMayWrite.everyone => 'everyone',
      WhoMayWrite.nobodyNew => 'nobody',
    });
    _settings = await api.settings();
    _tell();
  });

  // Conversations.

  @override
  DirectChat chatWith(String userId) =>
      _chats.values
          .where((chat) => chat.isPairWith(userId) && chat.isKnown)
          .firstOrNull ??
      _unsent.where((chat) => chat.isPairWith(userId)).firstOrNull ??
      _add(SyncedChat.fresh(this, {userId}, isGroup: false));

  @override
  DirectChat newGroup(Set<String> userIds, {String name = ''}) =>
      _add(SyncedChat.fresh(this, userIds, isGroup: true, name: name));

  SyncedChat _add(SyncedChat chat) {
    _unsent.add(chat);
    return chat;
  }

  /// Makes a conversation on the server out of one that exists only here.
  Future<void> create(SyncedChat chat) async {
    if (!isApproved) throw ApiException.offline;
    for (var tries = 0; ; tries++) {
      try {
        final nonce = await alone(() => _startNew(chat));
        return await _fill(nonce, chat);
      } on ApiException catch (error) {
        // A device came or went since.
        if (error.problem != ApiProblem.stale || tries == 2) rethrow;
      }
    }
  }

  Future<String> _startNew(SyncedChat chat) async {
    final users = chat.userIds;
    final kind = chat.isGroup ? ConversationKind.group : ConversationKind.pair;
    final offered = await api.packagesForNew(users);
    final group = await store.start(
      kind: kind,
      other: chat.isGroup ? null : users.single,
      devices: offered,
      serverKey: serverKey,
    );
    chat.startedWith = group.nonce;
    await _keepNew(group.nonce, {
      'kind': kind.name,
      'user_ids': [...users],
      'name': chat.name,
      'texts': chat.firstTexts,
    });
    await store.setNote(name: startingNote(group.nonce), text: _new);
    try {
      await _sendNew(group);
    } on ApiException catch (error) {
      if (isRefusal(error)) await _forgetStart(group);
      rethrow;
    }
    return group.nonce;
  }

  Future<void> _sendNew(StartedGroup group) async {
    final what = (await _readNew())[group.nonce] as Json;
    final server = await api.create(
      ConversationKind.values.byName(what['kind'] as String),
      {...(what['user_ids'] as List).cast<String>()},
      group,
    );
    // Before the library lets go of the group, or a crash would lose the texts.
    await _keepNew(group.nonce, {...what, 'id': server.id});
    await store.started(
      nonce: group.nonce,
      conversation: server.id,
      groupId: server.groupId ?? '',
      before: 0,
      now: nowMs(),
    );
    await store.setNote(name: startingNote(group.nonce));
    _lineOf(server.id, server).server = server;
  }

  /// Writes what a new conversation begins with. [chat] is null if the app was started again
  /// since.
  Future<void> _fill(String nonce, SyncedChat? chat) async {
    if (!_filling.add(nonce)) return;
    try {
      await _fillOnce(nonce, chat);
    } finally {
      _filling.remove(nonce);
    }
  }

  final Set<String> _filling = {};

  Future<void> _fillOnce(String nonce, SyncedChat? chat) async {
    final what = (await _readNew())[nonce] as Json?;
    final id = what?['id'] as String?;
    if (what == null || id == null) return _keepNew(nonce, null);
    final line = _lineOf(id);
    if (chat != null) {
      _unsent.remove(chat);
      final there = _chats[id];
      _chats[id] = chat..line = line;
      // The other person was faster.
      if (there != null && there != chat) chat.takeOver(there);
    }
    await heard(line, null);
    // The first entry, or the welcome of whoever was faster.
    await line.sync();
    if (await store.number(conversation: id) == null) {
      // It is gone again, or this device still has to be let in.
      if (line.isGone) await _keepNew(nonce, null);
      return;
    }
    final name = what['name'] as String;
    if (name.isNotEmpty) {
      if (!await _fits(
        store.writeName(conversation: id, name: name, now: nowMs()),
      )) {
        _onProblem(
          'The name of your new group is too long, so it has none yet.',
        );
      }
      await _keepNew(nonce, {...what, 'name': ''});
    }
    for (final text in (what['texts'] as List).cast<Json>()) {
      final message = text['id'] as String;
      // The person may have taken it back.
      if (!(chat?.isWaiting(message) ?? true)) continue;
      final fits = await _fits(
        store.writeText(
          conversation: id,
          message: message,
          text: WrittenText(body: text['body'] as String, files: const []),
          now: nowMs(),
        ),
      );
      // A chat that is there still has it, and shows that it was refused.
      if (!fits && chat == null) {
        _onProblem(
          'A message that you wrote before the app closed is too long, so it was '
          'not sent.',
        );
      }
    }
    await _keepNew(nonce, null);
    if (_isHere(line)) await _chatOf(line).refresh();
  }

  /// Answers false if what [write] writes is too long, which trying again can't change.
  static Future<bool> _fits(Future<void> write) async {
    try {
      await write;
      return true;
    } on MessageError catch (error) {
      if (error != MessageError.tooLarge) rethrow;
      return false;
    }
  }

  /// Declines a request, or leaves.
  Future<void> forgetAfter(LineSync line, Future<void> Function() leave) async {
    _forgets.add(line.id);
    try {
      await leave();
    } on Object {
      _forgets.remove(line.id);
      rethrow;
    }
    line.isGone = true;
    await heard(line, line.server);
  }

  void readUpTo(String id, int number) => run(() async {
    await store.setRead(conversation: id, number: number);
    _cleared.add(id);
    await _chats[id]?.refresh();
    await api.setRead(id, number);
  });

  @override
  Future<List<DirectFound>> search(String words) => act(() async {
    final found = await store.search(words: words, most: 100);
    return [
      for (final one in found)
        if (_chats[one.conversationId] case final chat?)
          (chat: chat, message: chat.readMessage(one.message)),
    ];
  });

  // Files.

  /// Keeps what is needed to open [file] when it is asked for by its id. [from] is the
  /// device that sent it.
  void knowFile(
    SealedFile file, {
    required String conversation,
    required String from,
  }) {
    _sealed[file.id] = file;
    files.know(file.id, conversation: conversation, from: from);
  }

  SealedFile _keyOf(String fileId) =>
      _sealed[fileId] ??
      (throw const ApiException(
        ApiProblem.notFound,
        'That file is not here any more.',
      ));

  @override
  Future<Uint8List> readFile(String fileId, {required int limit}) =>
      act(() async {
        final file = _keyOf(fileId);
        if (file.size > limit) {
          throw const ApiException(
            ApiProblem.refused,
            'That file is too large to show.',
          );
        }
        await files.bringNow(file);
        return sealedFiles.read(file, limit: limit);
      });

  @override
  Future<void> downloadFile(
    String fileId,
    File target, {
    required int size,
    void Function(int received)? onProgress,
  }) => act(() async {
    final file = _keyOf(fileId);
    await files.bringNow(file, onProgress: onProgress);
    await sealedFiles.save(file, target);
  });

  /// Whether the server still has a file that this person sent.
  Future<bool> hasFile(String id) => _null9.hasFile(id);

  static const _unwantedNote = 'unwanted_files';

  /// Deletes files whose message is deleted, here and on the server, now or once that works.
  Future<void> deleteFiles(Iterable<String> ids) async {
    await files.forget(ids);
    final before = await store.note(name: _unwantedNote);
    final all = {...?before?.split(' '), ...ids};
    if (all.isEmpty) return;
    await store.setNote(name: _unwantedNote, text: all.join(' '));
    run(_deleteUnwanted);
  }

  Future<void> _deleteUnwanted() async {
    final note = await store.note(name: _unwantedNote);
    if (note == null) return;
    final left = {...note.split(' ')};
    for (final id in [...left]) {
      try {
        await _null9.cancelFile(id);
      } on ApiException catch (error) {
        if (!isRefusal(error)) break;
      }
      left.remove(id);
    }
    await store.setNote(
      name: _unwantedNote,
      text: left.isEmpty ? null : left.join(' '),
    );
  }

  // The end.

  @override
  Future<void> close({required bool erases}) async {
    if (_isClosed) return;
    _isClosed = true;
    for (final subscription in _listening) {
      unawaited(subscription.cancel());
    }
    _known.removeListener(_onKnown);
    for (final chat in [..._chats.values, ..._unsent]) {
      try {
        chat.throwVoiceAway();
      } on Object catch (error) {
        // It is only in memory. The file still has to be closed and erased.
        debugPrint('A recording did not end: ${error.runtimeType}');
      }
    }
    _blocks.removeListener(_onBlocks);
    for (final line in _lines.values) {
      line.links.close();
    }
    _retry?.cancel();
    for (final timer in _timers) {
      timer.cancel();
    }
    // Only what uses the file now, and that never waits for long. What goes wrong there
    // must not keep the file open, or here.
    while (_work.isNotEmpty) {
      await Future.wait([
        for (final work in _work) work.then((_) {}, onError: (_) {}),
      ]);
    }
    // Not before, because that work still tells of messages.
    await Future.wait([_arrivals.close(), _cleared.close()]);
    _store?.dispose();
    if (!erases || await _file.erase()) return;
    throw const ApiException(
      ApiProblem.refused,
      'Your private messages could not be deleted from this device. They are sealed. Sign '
      'in and out again to try once more.',
    );
  }
}
