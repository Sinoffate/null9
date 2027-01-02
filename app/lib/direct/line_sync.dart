import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import '../api/null9_api.dart';
import '../call/keys/messages.dart';
import '../random_id.dart';
import 'direct_api.dart';
import 'direct_links.dart';

int nowMs() => DateTime.now().millisecondsSinceEpoch;

/// What a [LineSync] needs from the rest.
abstract interface class LineHost {
  /// This person's id.
  String get me;
  DirectApi get api;
  MessageStore get store;

  /// Whether the server gives this device key packages of others.
  bool get isApproved;
  List<int> get serverKey;
  bool get isClosed;

  /// The direct connections of [line].
  DirectLinks linksOf(LineSync line);

  /// The server answered about [line]. [LineSync.server] is null if the conversation is gone.
  Future<void> heard(LineSync line, ServerConversation? before);

  /// New entries are in the file.
  Future<void> received(LineSync line, List<LineEvent> events);

  /// Makes sure that the server has these files, before a message with them goes there.
  Future<void> bringFiles(List<String> ids);

  /// A device let this one into its person's own group.
  Future<void> letIn(String identity);

  /// Runs [work], which starts a group, when no other group is being started. One that the
  /// server hasn't answered for yet looks the same as one that a crash left behind.
  Future<T> alone<T>(Future<T> Function() work);

  /// Something in the file or in [LineSync.trouble] changed.
  void changed(LineSync line);

  /// Asks for another [LineSync.sync] after [wait]. With [tidy], it also makes a change that
  /// everyone else left undone.
  void later(LineSync line, Duration wait, {bool tidy = false});
}

/// Why something waits here, although the keys would allow it.
enum LineTrouble { refused, notAccepted }

/// Keeps one conversation on this device in step with its line on the server.
class LineSync {
  LineSync(this._host, this.id, {this.server});

  final LineHost _host;
  final String id;

  /// What the server said last. From before the app started, until it answers.
  ServerConversation? server;

  /// Whether [server] has to be asked for again.
  bool isDirty = true;

  /// Whether the server doesn't have this conversation, or no longer for this person.
  bool isGone = false;

  /// Whether everything that the server had was read since the app started.
  bool hasCaughtUp = false;
  LineTrouble? trouble;

  final _random = Random();

  /// Entries that came by themselves.
  final _pushed = <int, ServerEntry>{};

  late final DirectLinks links = _host.linksOf(this);

  /// The messages of this device that are on their way to the others, by number. Each
  /// answers whether everyone or the server has the contents.
  final _deliveries = <int, Future<bool>>{};

  /// The place whose contents are missing, and when to ask the server about it again.
  ({int number, DateTime askAt, Duration wait})? _missing;

  /// The highest number that this device heard of.
  int get lastHeard => max(_lastHeard, server?.lastNumber ?? 0);
  int _lastHeard = 0;
  set lastHeard(int number) => _lastHeard = max(_lastHeard, number);

  /// The entry for which this device asked to be put back.
  int? _askedBack;

  /// Those for whom key packages were asked last, and when.
  var _askedFor = <String>{};
  DateTime? _askedAt;

  /// When it is this device's turn to add someone else's, if nobody was faster.
  DateTime? _turnAt;

  Future<void>? _running;
  Future<void>? _next;

  DirectApi get _api => _host.api;
  MessageStore get _store => _host.store;

  /// The server sent [entry] by itself.
  void push(ServerEntry entry) {
    // Only what comes next is of use, and everything can be fetched again.
    if (_pushed.length > 200) _pushed.clear();
    _pushed[entry.number] = entry;
    lastHeard = entry.number;
    if (!entry.isPlace) links.settle(entry.number);
  }

  /// Reads what is new and sends what waits. If it runs already, it runs once more. Throws
  /// an [ApiException] if the server could not be asked, or refused a change of the group.
  Future<void> sync({bool tidy = false}) {
    final running = _running;
    if (running == null) {
      return _running = _run(tidy: tidy).whenComplete(() => _running = null);
    }
    return _next ??= running.then((_) {}, onError: (_) {}).then((_) {
      _next = null;
      return sync(tidy: tidy);
    });
  }

  Future<void> _run({required bool tidy}) async {
    // More turns than this mean that the server never agrees.
    for (var turn = 0; turn < 50; turn++) {
      if (_host.isClosed) return;
      if (isDirty) {
        isDirty = false;
        final before = server;
        try {
          final now = await _api.conversation(id);
          if (_host.isClosed) return;
          isGone = now == null;
          server = now ?? server;
        } on ApiException {
          isDirty = true;
          rethrow;
        }
        await _host.heard(this, before);
      }
      if (isGone) return;
      if (server case ServerConversation(needsGroup: true, isClosed: false)) {
        if (!_host.isApproved || !await _startAgain()) return;
        continue;
      }
      if (!await _read()) return _host.changed(this);
      if (isGone) return;
      hasCaughtUp = true;
      final isAdding = await _letWaitingIn();
      if (_host.isClosed) return;
      if (!await _send(tidy: tidy) && !isAdding) return _host.changed(this);
    }
    _host.later(this, const Duration(minutes: 1));
  }

  /// Puts what is new into the file. Answers whether this device is in the group and has
  /// everything.
  Future<bool> _read() async {
    final stored = await _store.conversation(conversation: id);
    if (stored == null || stored.state != ConversationState.open) {
      if (stored?.state == ConversationState.notPrivate) return false;
      if (!await _join(stored?.number)) {
        // Then it still has to ask for that.
        return stored?.state == ConversationState.putBack;
      }
    }
    for (var isJoining = false; ; isJoining = true) {
      try {
        return await _receive();
      } on MessageError catch (error) {
        if (error != MessageError.notCaughtUp || isJoining) rethrow;
        // Perhaps this device was put back meanwhile, behind what it has.
        final number = await _store.number(conversation: id);
        if (!await _join(number)) return false;
      }
    }
  }

  /// Uses the welcome that the server has for this device, if there is a new one.
  Future<bool> _join(int? number) async {
    final welcome = await _api.welcome(id);
    if (welcome == null || number != null && welcome.number <= number) {
      return false;
    }
    final kind = server!.kind;
    try {
      final by = await _store.join(
        conversation: id,
        kind: kind,
        other: server!.otherThan(_host.me),
        serverKey: _host.serverKey,
        welcome: welcome,
        now: nowMs(),
      );
      if (isGone) {
        // The person declined it while it was on its way.
        await _store.forget(conversation: id);
        return false;
      }
      if (kind == ConversationKind.own) await _host.letIn(by);
    } on MessageError catch (error) {
      if (error != MessageError.refused) rethrow;
      await _askBack(welcome.groupId, welcome.number);
      return false;
    }
    _askedBack = null;
    await _store.setNote(name: goneNote(id));
    _host.changed(this);
    return true;
  }

  Future<void> _askBack(String groupId, int number) async {
    if (_askedBack == number) return;
    await _api.putBack(id, groupId: groupId, number: number);
    _askedBack = number;
  }

  /// Answers whether this device may write now: everything is read, apart from messages
  /// whose contents are still on their way.
  Future<bool> _receive() async {
    final start = await _store.number(conversation: id);
    // The person left meanwhile, and took it off this device.
    if (start == null) return true;
    var number = start;
    var isWaiting = false;
    if (_missing case final missing?
        when !missing.askAt.isAfter(DateTime.now())) {
      // Perhaps the news about it got lost.
      _pushed.clear();
    }
    for (var hasMore = true; hasMore;) {
      var entries = <ServerEntry>[];
      for (
        var next = _pushed.remove(number + 1);
        next != null;
        next = _pushed.remove(next.number + 1)
      ) {
        entries.add(next);
      }
      _pushed.removeWhere((old, _) => old <= number);
      if (entries.isEmpty) {
        // The server said how far the line goes, so most of them need no request.
        if (number >= lastHeard) break;
        (:entries, :hasMore) = await _api.entries(id, after: number);
      } else {
        hasMore = entries.last.number < lastHeard;
      }
      if (entries.isEmpty) break;
      if (_host.isClosed) return true;
      lastHeard = entries.last.number;
      final all = <LineEntry>[];
      // Those that came directly, with the devices that wait to hear that they arrived.
      final direct = <int, String>{};
      for (final one in entries) {
        // The other devices may wait for word of the ones before.
        if (one.isPlace && one.from == _ownSession && all.isNotEmpty) break;
        final whole = await _whole(one);
        if (whole == null) {
          isWaiting = all.isEmpty;
          break;
        }
        if (one.isPlace) direct[one.number] = one.from!;
        all.add(whole);
      }
      if (_host.isClosed) return true;
      if (all.length < entries.length) {
        for (final one in entries.skip(all.length)) {
          // What came meanwhile is newer.
          _pushed.putIfAbsent(one.number, () => one);
        }
        if (isWaiting) break;
        hasMore = true;
      }
      final events = await _store.receive(
        conversation: id,
        entries: all,
        now: nowMs(),
      );
      if (all.any((one) => one.kind == LineKind.proposal)) {
        // Someone has to make that change, but not everyone at once.
        _host.later(this, _aWhile(), tidy: true);
      }
      await _host.received(this, events);
      final now = await _store.number(conversation: id);
      if (now == null) return true;
      links.read(now, {
        for (final MapEntry(key: one, value: from) in direct.entries)
          if (one <= now) one: from,
      });
      _deliveries.removeWhere((one, _) => one <= now);
      // It stopped at one that it can't use, and `next` says what to do then.
      if (now == number) break;
      number = now;
    }
    if (number > start) _have(number);
    final stored = await _store.conversation(conversation: id);
    if (stored?.state != ConversationState.open) return true;
    if (!isWaiting) {
      _missing = null;
      await _store.caughtUp(conversation: id, last: max(lastHeard, number));
      return true;
    }
    _askLater(number + 1);
    if (!_isOnlyMessagesAfter(number)) return false;
    // Nobody may hold up a removal with a place that stays empty.
    await _store.caughtUp(conversation: id, last: number);
    return true;
  }

  String get _ownSession => links.me;

  /// [one] with its contents, or null while they are missing.
  Future<LineEntry?> _whole(ServerEntry one) async {
    final sha256 = one.sha256;
    if (sha256 == null) return one.entry;
    if (one.from != _ownSession) {
      final contents = one.from == null
          ? null
          : links.contentsOf(one.number, from: one.from!, sha256: sha256);
      return contents == null ? null : one.withContents(contents);
    }
    final nonce = one.entry.nonce;
    final sealed = nonce == null
        ? null
        : await _store.sealed(conversation: id, nonce: nonce);
    // An older copy of the file. The server ends that place.
    if (sealed == null || !DirectLinks.hasHash(sealed, sha256)) return null;
    // Only once the others have it. Until then it may have to be sealed again.
    final delivery = _deliveries[one.number] ??= _deliver(one.number, sealed);
    final bool isThere;
    try {
      isThere = await delivery;
    } on ApiException {
      _deliveries.remove(one.number)?.ignore();
      rethrow;
    }
    if (isThere) return one.withContents(sealed);
    _deliveries.remove(one.number)?.ignore();
    // The place has ended, or will soon.
    final newer = _pushed[one.number];
    if (newer != null && !newer.isPlace) {
      _pushed.remove(one.number);
      return newer.entry;
    }
    final (:entries, hasMore: _) = await _api.entries(
      id,
      after: one.number - 1,
    );
    final now = entries.firstOrNull;
    return now == null || now.number != one.number || now.isPlace
        ? null
        : now.entry;
  }

  /// Gives everyone the contents of a message that has its place. Answers false if that is
  /// too late.
  Future<bool> _deliver(int number, Uint8List sealed) async {
    if (await links.deliver(number, sealed)) return true;
    // The server said already that the place has ended. The message gets a new one.
    if (_pushed[number] case final now? when !now.isPlace) return false;
    try {
      await _api.fill(id, number, sealed);
      return true;
    } on ApiException catch (error) {
      if (!isRefusal(error)) rethrow;
      return false;
    }
  }

  /// Whether nothing but messages of others can stand after entry [number], so that whoever
  /// writes now misses no change of the group.
  bool _isOnlyMessagesAfter(int number) {
    for (var next = number + 1; next <= lastHeard; next++) {
      final one = _pushed[next];
      if (one == null || one.from == _ownSession) return false;
      final kind = one.entry.kind;
      if (kind == LineKind.proposal || kind == LineKind.commit) return false;
    }
    return true;
  }

  /// The server ends a place after 30 seconds, and says so. This is for when that gets lost.
  void _askLater(int number) {
    final before = _missing;
    final now = DateTime.now();
    if (before?.number == number && before!.askAt.isAfter(now)) return;
    final wait = before?.number == number
        ? before!.wait * 2
        : const Duration(seconds: 10);
    _missing = (number: number, askAt: now.add(wait), wait: wait);
    _host.later(this, wait + const Duration(milliseconds: 100));
  }

  /// What [_have] says next, or null while nothing waits.
  int? _has;

  /// The server may now forget everything up to [number], as far as this device goes. It
  /// hears that once a second at most.
  void _have(int number) {
    final isWaiting = _has != null;
    _has = number;
    if (isWaiting) return;
    Timer(const Duration(seconds: 1), () async {
      final has = _has!;
      _has = null;
      if (_host.isClosed || isGone) return;
      try {
        await _api.have(id, has);
      } on ApiException {
        // It keeps them a little longer. The next number says it again.
      }
    });
  }

  Duration _aWhile() => Duration(seconds: 5 + _random.nextInt(26));

  /// Sends the next thing that waits. Answers whether there may be more.
  Future<bool> _send({required bool tidy}) async {
    final step = await _store.next(conversation: id, now: nowMs(), tidy: tidy);
    switch (step.kind) {
      case NextKind.message || NextKind.commit || NextKind.leave:
        return _post(step);
      case NextKind.putBack:
        await _askBack(step.groupId, step.number);
      case NextKind.nothing ||
          NextKind.held ||
          NextKind.notPrivate ||
          NextKind.leaving ||
          NextKind.notApproved ||
          NextKind.out:
    }
    return false;
  }

  Future<bool> _post(NextStep step) async {
    if ((server?.isClosed ?? false) && step.kind != NextKind.leave) {
      return false;
    }
    final isDirect =
        step.kind == NextKind.message &&
        links.isComplete &&
        DirectLinks.fits(step.data);
    try {
      if (!isDirect) await _host.bringFiles(step.fileIds);
      final placed = await _api.post(id, step, isDirect: isDirect);
      trouble = null;
      lastHeard = placed.number;
      if (isDirect) {
        // Now, even if this device still waits for something before it.
        _deliveries[placed.number] = _deliver(placed.number, step.data)
          ..ignore();
      }
      await _store.accepted(
        conversation: id,
        nonce: step.nonce,
        number: placed.number,
        sentAt: placed.sentAt.millisecondsSinceEpoch,
      );
      if (step.kind != NextKind.leave) return true;
      isGone = true;
      await _host.heard(this, server);
      return false;
    } on ApiException catch (error) {
      switch (error.problem) {
        case ApiProblem.stale:
          await _store.stale(conversation: id);
          isDirty = true;
          return true;
        case ApiProblem.needsGroup:
          isDirty = true;
          return true;
        case ApiProblem.notReachable:
          await _store.holdKey(conversation: id, nonce: step.nonce);
          trouble = LineTrouble.refused;
          isDirty = true;
        case ApiProblem.notAccepted:
          await _store.holdKey(conversation: id, nonce: step.nonce);
          trouble = LineTrouble.notAccepted;
        case ApiProblem.forbidden when step.kind == NextKind.message:
          // The server is about to take this device out, or did.
          isDirty = true;
          rethrow;
        case ApiProblem.refused || ApiProblem.forbidden || ApiProblem.conflict:
          await _store.refused(conversation: id, nonce: step.nonce);
          if (step.kind != NextKind.message) rethrow;
          return true;
        case ApiProblem.notFound:
          isDirty = true;
          rethrow;
        default:
          rethrow;
      }
      if (step.kind == NextKind.commit) rethrow;
      return false;
    }
  }

  /// Adds the devices that wait to come in, as far as this app may. Answers whether there is
  /// something to send now.
  Future<bool> _letWaitingIn() async {
    final here = server;
    if (here == null || here.isClosed || !_host.isApproved) return false;
    final waiting = <String, WaitingDevice>{};
    for (final one in here.waiting) {
      final isOwn = one.userId == _host.me;
      if (!isOwn && one.reason == 'new') continue;
      // A restored server may still have them in its list.
      if (!isOwn && await _hasLeft(one.userId)) continue;
      waiting[one.sessionId] = one;
    }
    if (waiting.isEmpty) {
      _askedFor = {};
      return false;
    }
    final isOnlyOthers = waiting.values.every((one) => one.userId != _host.me);
    // Whoever writes can't wait, or that device would miss it.
    if (isOnlyOthers && (await _store.outgoing(conversation: id)).isEmpty) {
      final now = DateTime.now();
      if (_turnAt == null) {
        // Another app may be faster.
        final wait = _aWhile();
        _turnAt = now.add(wait);
        isDirty = true;
        _host.later(this, wait);
      }
      if (now.isBefore(_turnAt!)) return false;
    }
    _turnAt = null;
    // The server gives out few key packages, so a device that was looked at waits.
    final isNew = !_askedFor.containsAll(waiting.keys);
    final asked = _askedAt;
    if (!isNew &&
        asked != null &&
        DateTime.now().difference(asked) < const Duration(minutes: 10)) {
      return false;
    }
    _askedFor = {...waiting.keys};
    _askedAt = DateTime.now();
    final offered = await _api.packages(id);
    final mine = <OfferedDevice>[], theirs = <OfferedDevice>[];
    for (final one in offered) {
      if (!one.identity.startsWith('${_host.me}:')) {
        // The server hands out all that wait.
        if (waiting.containsKey(one.identity.split(':').last)) theirs.add(one);
      } else if (await _isKnown(one)) {
        mine.add(one);
      }
    }
    var isAdded = false;
    for (final devices in [mine, theirs]) {
      if (devices.isEmpty) continue;
      try {
        await _store.add(conversation: id, devices: devices);
        isAdded = true;
      } on MessageError {
        // An unknown device is here, or the server gave something that can't be used.
      }
    }
    return isAdded;
  }

  /// Whether only the person may add this one again.
  Future<bool> _hasLeft(String userId) =>
      _store.hasLeft(conversation: id, userId: userId);

  Future<bool> _isKnown(OfferedDevice device) async {
    try {
      return await _store.isKnown(device: device);
    } on MessageError {
      return false;
    }
  }

  /// Asks for the key package of one device that waits here and adds it, because the person
  /// said that it is theirs.
  Future<bool> letIn(String sessionId) async {
    final offered = (await _api.packages(id))
        .where((one) => one.identity == '${_host.me}:$sessionId')
        .toList();
    if (offered.isEmpty) return false;
    await _store.add(conversation: id, devices: offered);
    await sync();
    return true;
  }

  /// Makes new keys for a conversation whose group is lost. Answers false if that is not
  /// possible now.
  Future<bool> _startAgain() => _host.alone(() async {
    final here = server!;
    // This person left it or was taken out, and only a restored server lists them again.
    if (here.kind == ConversationKind.group &&
        await _store.note(name: goneNote(id)) != null) {
      return false;
    }
    final offered = await _api.packages(id);
    final isKnown = await _store.number(conversation: id) != null;
    final StartedGroup group;
    try {
      group = isKnown
          ? await _store.startAgain(
              conversation: id,
              devices: offered,
              serverKey: _host.serverKey,
            )
          : await _store.start(
              kind: here.kind,
              other: here.otherThan(_host.me),
              devices: offered,
              serverKey: _host.serverKey,
            );
    } on MessageError {
      return false;
    }
    await _store.setNote(name: startingNote(group.nonce), text: id);
    try {
      await finishStartingAgain(group);
    } on ApiException catch (error) {
      if (!isRefusal(error)) rethrow;
      // Someone was faster, or a device came or went meanwhile.
      if (error.problem != ApiProblem.stale) return false;
    }
    isDirty = true;
    return true;
  });

  /// Hands a new group for this conversation to the server, also once more after a crash.
  Future<void> finishStartingAgain(StartedGroup group) async {
    try {
      await _api.startGroup(id, group);
    } on ApiException catch (error) {
      if (isRefusal(error)) {
        await _store.neverStarted(nonce: group.nonce);
        await _store.setNote(name: startingNote(group.nonce));
      }
      rethrow;
    }
    final now = await _api.conversation(id);
    if (now == null) throw ApiException.notNull9;
    server = now;
    final first = group.commit == null
        ? null
        : (await _api.entries(
            id,
            after: 0,
          )).entries.where((one) => one.entry.nonce == group.nonce).firstOrNull;
    await _store.started(
      nonce: group.nonce,
      conversation: id,
      groupId: now.groupId ?? randomId(),
      before: first == null ? now.lastNumber : first.number - 1,
      now: nowMs(),
    );
    await _store.setNote(name: startingNote(group.nonce));
  }
}

/// Where the file says what a group is for that the server hasn't answered for yet.
String startingNote(String nonce) => 'starting:$nonce';

/// Where the file says that this person was no longer in a conversation. Kept when the rest of
/// it is deleted.
String goneNote(String id) => 'gone:$id';

/// Whether the server got the request and said no, so that nothing came of it.
bool isRefusal(ApiException error) => switch (error.problem) {
  ApiProblem.offline ||
  ApiProblem.notNull9 ||
  ApiProblem.signedOut ||
  ApiProblem.notReady ||
  ApiProblem.tooFast => false,
  _ => true,
};
