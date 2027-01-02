import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../call/keys/messages.dart';
import '../files/outgoing_file.dart';
import '../picture_words/outgoing_words.dart';
import '../random_id.dart';
import '../voice_messages/voice_draft.dart';
import '../voice_messages/voice_file.dart';
import 'direct_messages.dart';
import 'line_sync.dart';
import 'synced_direct.dart';

DateTime _timeOf(int ms) => DateTime.fromMillisecondsSinceEpoch(ms);

class _Outgoing implements DirectOutgoing {
  _Outgoing({
    required this.id,
    required this.body,
    this.replyTo,
    this.files = const [],
    required this.createdAt,
  });

  @override
  final String id;
  @override
  final String body;
  @override
  final String? replyTo;
  @override
  final List<OutgoingFile> files;
  @override
  final DateTime createdAt;
  @override
  OutgoingState state = OutgoingState.sending;
  @override
  double? progress;

  /// Those that are sealed already, and that the server has if it needs them.
  final sealed = <OutgoingFile, SealedFile>{};
  bool get isSealed => files.every(sealed.containsKey);
}

/// One conversation of [SyncedDirect].
class SyncedChat extends ChangeNotifier implements DirectChat {
  SyncedChat.of(this._direct, LineSync this.line)
    : _isGroup = null,
      _firstIds = const {},
      _firstName = '';

  /// One that exists only here until the first message.
  SyncedChat.fresh(
    this._direct,
    this._firstIds, {
    required bool this._isGroup,
    String name = '',
  }) : _firstName = name;

  final SyncedDirect _direct;
  final bool? _isGroup;
  final Set<String> _firstIds;
  final String _firstName;

  /// Null until the server has it.
  LineSync? line;

  /// The number of the group that the server may be making out of this.
  String? startedWith;

  static int _keys = 0;
  @override
  final String key = 'direct-${_keys++}';

  @override
  String? get id => line?.id;

  /// Whether it is among the conversations of the person.
  bool get isKnown => line != null && !_isDropped;
  bool _isDropped = false;

  StoredConversation? _stored;
  List<ConversationMember> _members = const [];

  /// Who left, although the server still lists them, as a restored one does.
  Set<String> _left = const {};
  Map<String, String> _codes = const {};

  @override
  bool get isGroup => _isGroup ?? line!.server?.kind == ConversationKind.group;

  /// Everyone else, as the server lists them. Who can read is in [devices].
  Set<String> get userIds => switch (line?.server) {
    final server? =>
      {...server.people}
        ..remove(_direct.me)
        ..removeAll(_left),
    null => _firstIds,
  };

  bool isPairWith(String userId) =>
      !isGroup && userIds.length == 1 && userIds.single == userId;

  @override
  List<DirectPerson> get others => [
    for (final id in userIds) _direct.personOf(id),
  ];

  @override
  String get name => switch (_stored?.name) {
    final name? when name.isNotEmpty => name,
    _ => _firstName,
  };

  @override
  String? get runBy => line?.server?.runBy;

  @override
  DirectState get state => switch (line) {
    null => DirectState.open,
    LineSync(isGone: true) => DirectState.closed,
    LineSync(:final server) => switch (server?.state) {
      'closed' => DirectState.closed,
      'request' => DirectState.request,
      _ => DirectState.open,
    },
  };

  @override
  int get unread => _stored?.unread ?? 0;
  @override
  int get newest => line?.lastHeard ?? 0;
  @override
  DateTime? get lastAt => switch (_stored?.lastAt) {
    final at? => _timeOf(at),
    null => null,
  };

  @override
  bool get notifies => line?.server?.notifies ?? true;

  @override
  Future<void> setNotifies(bool notifies) => _direct.act(() async {
    final line = _there;
    await _direct.api.setNotifies(line.id, notifies: notifies);
    await _askServer();
  });

  LineSync get _there =>
      line ??
      (throw const ApiException(
        ApiProblem.refused,
        'Write something first. The conversation begins with that.',
      ));

  Future<void> _askServer() async {
    final line = _there..isDirty = true;
    await line.sync();
  }

  // What was written.

  static const _page = 50;
  int _shown = _page;
  bool _isOpen = false;
  @override
  List<DirectEntry> entries = const [];
  @override
  bool isLoaded = false;
  @override
  bool hasOlder = false;

  @override
  Future<void> open() => _direct.act(() async {
    _isOpen = true;
    line?.links.want();
    await refresh();
  });

  @override
  Future<void> loadOlder() => _direct.act(() async {
    _shown += _page;
    await refresh();
  });

  @override
  Future<void> loadTo(String id) => _direct.act(() async {
    _isOpen = true;
    bool isThere() =>
        entries.any((one) => one is DirectMessage && one.id == id);
    await refresh();
    while (!isThere() && hasOlder) {
      _shown = _shown * 2;
      await refresh();
    }
  });

  @override
  Future<List<DirectMessage>> messagesWithFiles({int? before}) =>
      _direct.act(() async {
        final id = line?.id;
        // Nothing of it is in the file before the first message, or after it was forgotten.
        if (id == null ||
            await _direct.store.conversation(conversation: id) == null) {
          return const [];
        }
        final found = await _direct.store.withFiles(
          conversation: id,
          before: before,
          most: _page,
        );
        return [...found.map(readMessage)];
      });

  Future<void>? _refreshing;
  Future<void>? _refreshingNext;

  /// Reads from the file what is shown.
  Future<void> refresh() {
    final running = _refreshing;
    if (running == null) {
      return _refreshing = _refresh().whenComplete(() => _refreshing = null);
    }
    return _refreshingNext ??= running.then((_) {}, onError: (_) {}).then((_) {
      _refreshingNext = null;
      return refresh();
    });
  }

  Future<void> _refresh() async {
    final id = line?.id;
    if (id != null && !_direct.isClosed && !_isDropped) {
      final store = _direct.store;
      final stored = await store.conversation(conversation: id);
      final members = stored?.state == ConversationState.open
          ? await store.members(conversation: id)
          : const <ConversationMember>[];
      final here = {for (final one in members) one.identity.split(':').first};
      final left = {
        if (here.isNotEmpty)
          for (final user in {...?line?.server?.people}.difference(here))
            if (await store.hasLeft(conversation: id, userId: user)) user,
      };
      final codes = {
        // Only where they can be seen, because each takes a while.
        if (_isOpen || members.any(isUnknown))
          for (final one in members)
            if (one.identity != _direct.ownIdentity)
              one.identity: ?await _codeOf(id, one),
      };
      // At once, so that there is never a warning without its code.
      _stored = stored;
      _members = members;
      _left = left;
      _codes = codes;
      if (_stored != null) {
        _waiting = await store.outgoing(conversation: id);
        for (final one in _waiting) {
          // It got there with the conversation itself.
          _unwritten.removeWhere((old) => old.id == one.id);
        }
        if (_isOpen) {
          final before = _newestShown;
          final page = await store.entries(conversation: id, most: _shown);
          entries = [for (final one in page.entries) ?_readEntry(one)];
          // What is new must not push out what is on screen.
          final now = _newestShown;
          if (isLoaded && now > before) {
            _shown += entries.where((one) => one.number > before).length;
          }
          hasOlder = page.hasOlder;
          isLoaded = true;
        }
      } else if (_isOpen) {
        isLoaded = true;
      }
    } else if (_isOpen) {
      isLoaded = true;
    }
    _changed();
  }

  Future<String?> _codeOf(String id, ConversationMember member) async {
    try {
      return await _direct.codeWith(id, member.identity);
    } on MessageError {
      // It has left since the list was made.
      return null;
    }
  }

  int get _newestShown => entries.isEmpty ? 0 : entries.last.number;

  void connectionChanged() => _changed();

  void _changed() {
    if (_direct.isClosed) return;
    notifyListeners();
    _direct.chatChanged();
  }

  DirectEntry? _readEntry(StoredEntry entry) {
    if (entry.message case final message?) return readMessage(message);
    final news = entry.news;
    if (news == null) return null;
    return DirectNews(
      news.number,
      _timeOf(news.at),
      DirectNewsKind.values.byName(news.kind.name),
      by: news.by,
      about: news.about,
      name: news.name,
      until: switch (news.until) {
        final until? => _timeOf(until),
        null => null,
      },
    );
  }

  SharedFile _fileOf(SealedFile file, DateTime sentAt) {
    final loadBy = _direct.files.loadBy(file, sentAt);
    final isOver = loadBy != null && loadBy.isBefore(DateTime.now());
    return SharedFile(
      id: file.id,
      name: file.name,
      size: file.size,
      hasWords: file.words != null,
      loadBy: loadBy,
      // Otherwise another device may still give it to this one.
      isGone: isOver && (isGroup || _direct.connectDirectly != true),
    );
  }

  DirectMessage readMessage(StoredMessage message) {
    final text = message.text;
    for (final file in text.files) {
      _direct.knowFile(file, conversation: line!.id, from: message.from);
    }
    final at = _timeOf(message.sentAt);
    final said = DateTime.tryParse(message.saidAt ?? '')?.toLocal();
    final isOff =
        said != null && said.difference(at).abs() > const Duration(hours: 1);
    return DirectMessage(
      message.number,
      at,
      id: message.id ?? '',
      authorId: message.from.split(':').first,
      body: text.body ?? '',
      replyTo: text.replyTo,
      files: [for (final file in text.files) _fileOf(file, at)],
      words: {for (final file in text.files) file.id: ?file.words},
      voiceLength: switch (text.voiceMs) {
        final ms? => Duration(milliseconds: ms),
        null => null,
      },
      reactions: [
        for (final one in message.reactions)
          Reaction(
            emoji: one.emoji,
            count: one.userIds.length,
            mine: one.userIds.contains(_direct.me),
            people: [
              for (final id in one.userIds)
                (id: id, name: _direct.personOf(id).name),
            ],
          ),
      ],
      isEdited: message.isEdited,
      saidAt: isOff ? said : null,
    );
  }

  // What waits.

  /// Not in the file yet, because the conversation or a file isn't on the server.
  final List<_Outgoing> _unwritten = [];
  List<WaitingMessage> _waiting = const [];

  /// The files of messages that were written since the app started, to show them.
  final Map<String, List<OutgoingFile>> _filesOf = {};

  @override
  List<DirectOutgoing> get outgoing {
    final isStuck =
        hold != null || state == DirectState.closed || !_direct.isConnected;
    for (final one in _unwritten) {
      if (isStuck && one.state == OutgoingState.sending) {
        one.state = OutgoingState.waiting;
      }
    }
    return [
      for (final one in _waiting)
        _Outgoing(
            id: one.id,
            body: one.text.body ?? '',
            replyTo: one.text.replyTo,
            files: _filesOf[one.id] ?? const [],
            createdAt: _timeOf(one.writtenAt),
          )
          ..state = one.isRefused
              ? OutgoingState.refused
              : isStuck
              ? OutgoingState.waiting
              : OutgoingState.sending,
      ..._unwritten,
    ];
  }

  /// What can be kept while the server makes the conversation: everything up to the first
  /// message with files.
  List<Json> get firstTexts => [
    for (final one in _unwritten.takeWhile((one) => one.files.isEmpty))
      {'id': one.id, 'body': one.body},
  ];

  bool isWaiting(String message) => _unwritten.any((one) => one.id == message);

  String _draft = '';
  @override
  String get draft => _draft;
  @override
  set draft(String text) {
    _draft = text;
    // So that the connection is there once it is sent.
    if (text.isNotEmpty) line?.links.want();
  }

  @override
  final draftFiles = ValueNotifier<List<OutgoingFile>>([]);
  @override
  final voiceDraft = ValueNotifier<VoiceDraft?>(null);

  @override
  void send(
    String body, {
    String? replyTo,
    List<OutgoingFile> files = const [],
  }) {
    _unwritten.add(
      _Outgoing(
        id: randomId(),
        body: body,
        replyTo: replyTo,
        files: files,
        createdAt: DateTime.now(),
      ),
    );
    line?.links.want();
    _changed();
    writeOut();
  }

  bool _isWriting = false;
  bool _writesAgain = false;

  /// Hands what waits to the file, and from there to the server.
  void writeOut() {
    if (_isWriting) {
      _writesAgain = true;
      return;
    }
    _isWriting = true;
    _direct.run(() async {
      try {
        await _writeAll();
      } finally {
        // Before anything is sent, which can take long. What is written meanwhile has to
        // be in the file at once, or it would be lost if the app closed.
        _isWriting = false;
        // Also after an error, or what came meanwhile would not even be in the file.
        if (_writesAgain) {
          _writesAgain = false;
          writeOut();
        }
      }
      if (line case final line? when !line.isGone) await line.sync();
    });
  }

  Iterable<_Outgoing> get _ready => _unwritten.where(
    (one) =>
        one.state == OutgoingState.sending ||
        one.state == OutgoingState.waiting,
  );

  Future<void> _writeAll() async {
    while (true) {
      final next = _ready.firstOrNull;
      if (next == null) break;
      // What needs no server still gets into the file.
      if (_direct.isClosed && (line == null || !next.isSealed)) return;
      next.state = OutgoingState.sending;
      try {
        await _write(next);
      } on ApiException catch (error) {
        next.progress = null;
        if (!isRefusal(error)) {
          next.state = OutgoingState.waiting;
          _changed();
          rethrow;
        }
        if (line == null) {
          _firstTrouble = error.problem;
          next.state = OutgoingState.waiting;
          return _changed();
        }
        if (error.problem == ApiProblem.notAccepted) {
          line!.trouble = LineTrouble.notAccepted;
          next.state = OutgoingState.failed;
        } else {
          next.state = OutgoingState.refused;
        }
        _changed();
      } on MessageError catch (error) {
        next.state = error == MessageError.tooLarge
            ? OutgoingState.refused
            : OutgoingState.failed;
        _changed();
      } on Exception {
        // The file changed or is gone from this device.
        next
          ..progress = null
          ..state = OutgoingState.failed;
        _changed();
      }
    }
  }

  /// Why the conversation could not begin.
  ApiProblem? _firstTrouble;

  Future<void> _write(_Outgoing one) async {
    if (line == null) {
      await _direct.create(this);
      _firstTrouble = null;
    }
    // Another chat may have taken over what waits here.
    if (!_unwritten.contains(one)) return;
    final there = _there;
    final id = there.id;
    for (final (place, file) in one.files.indexed) {
      if (one.sealed.containsKey(file)) continue;
      one.sealed[file] = await _direct.files.add(there, file, (part) {
        one.progress = (place + part) / one.files.length;
        _changed();
      });
    }
    if (_direct.isClosed) giveUpWords();
    await waitForWords(one.files);
    if (!_unwritten.contains(one)) {
      return _direct.deleteFiles(one.sealed.values.map((file) => file.id));
    }
    await _direct.store.writeText(
      conversation: id,
      message: one.id,
      text: WrittenText(
        body: one.body.isEmpty ? null : one.body,
        replyTo: one.replyTo,
        files: [for (final file in one.files) _withWords(one, file)],
        voiceMs: switch (one.files) {
          [final file] when one.body.isEmpty => claimedLength(
            SharedFile(id: '', name: file.name, size: file.size),
          )?.inMilliseconds,
          _ => null,
        },
      ),
      now: nowMs(),
    );
    _filesOf[one.id] = one.files;
    _unwritten.remove(one);
    await refresh();
  }

  /// The words go inside the message, so that the server never has them.
  SealedFile _withWords(_Outgoing one, OutgoingFile file) {
    final sealed = one.sealed[file]!;
    final words = file.words?.toSend ?? '';
    if (words.isEmpty) return sealed;
    return SealedFile(
      id: sealed.id,
      name: sealed.name,
      size: sealed.size,
      mediaType: sealed.mediaType,
      key: sealed.key,
      words: words,
    );
  }

  /// Sends what waits without the words that nobody has read yet, because the app closes.
  void giveUpWords() {
    for (final one in _unwritten) {
      for (final file in one.files) {
        file.words?.giveUp();
      }
    }
  }

  /// Takes what waits in [other], which turned out to be this same conversation.
  void takeOver(SyncedChat other) {
    _unwritten.addAll(other._unwritten);
    other._unwritten.clear();
    if (draft.isEmpty) draft = other.draft;
    if (voiceDraft.value == null) {
      voiceDraft.value = other.voiceDraft.value;
      other.voiceDraft.value = null;
    }
    other.wasDropped();
  }

  @override
  void retry(DirectOutgoing message) {
    line?.trouble = null;
    _firstTrouble = null;
    if (_unwritten.where((one) => one.id == message.id).firstOrNull
        case final one?) {
      one.state = OutgoingState.sending;
      _changed();
      return writeOut();
    }
    final id = line?.id;
    if (id == null) return;
    _direct.run(() async {
      await _direct.store.retry(conversation: id, message: message.id);
      await refresh();
      await line!.sync();
    });
  }

  @override
  void discard(DirectOutgoing message) {
    final before = _unwritten.length;
    final sealed = [
      for (final one in _unwritten)
        if (one.id == message.id)
          for (final file in one.sealed.values) file.id,
    ];
    _unwritten.removeWhere((one) => one.id == message.id);
    if (_unwritten.length < before) {
      if (sealed.isNotEmpty) _direct.run(() => _direct.deleteFiles(sealed));
      return _changed();
    }
    final id = line?.id;
    if (id == null) return;
    final files = [
      for (final one in _waiting)
        if (one.id == message.id)
          for (final file in one.text.files) file.id,
    ];
    _direct.run(() async {
      try {
        await _direct.store.discard(conversation: id, message: message.id);
      } on MessageError catch (error) {
        if (error != MessageError.onItsWay) rethrow;
        // Then it goes, and everyone is asked to delete it.
        await _direct.store.writeDelete(
          conversation: id,
          message: message.id,
          now: nowMs(),
        );
      }
      if (files.isNotEmpty) await _direct.deleteFiles(files);
      await refresh();
      await line!.sync();
    });
  }

  /// Writes something about a message or the group. It goes out by itself.
  Future<void> _put(
    Future<void> Function(MessageStore store, String id) write,
  ) => _direct.act(() async {
    final line = _there;
    await write(_direct.store, line.id);
    await refresh();
    _direct.run(line.sync);
  });

  @override
  Future<void> edit(DirectMessage message, String body) => _put(
    (store, id) => store.writeEdit(
      conversation: id,
      message: message.id,
      body: body,
      now: nowMs(),
    ),
  );

  @override
  Future<void> delete(DirectMessage message) => _put((store, id) async {
    await store.writeDelete(
      conversation: id,
      message: message.id,
      now: nowMs(),
    );
    if (message.files.isNotEmpty) {
      await _direct.deleteFiles(message.files.map((file) => file.id));
    }
  });

  @override
  Future<void> react(
    DirectMessage message,
    String emoji, {
    required bool reacted,
  }) => _put(
    (store, id) => store.writeReaction(
      conversation: id,
      message: message.id,
      emoji: emoji,
      on_: reacted,
      now: nowMs(),
    ),
  );

  @override
  Future<void> rename(String name) => _put(
    (store, id) => store.writeName(conversation: id, name: name, now: nowMs()),
  );

  @override
  void markRead() {
    final (id, stored) = (line?.id, _stored);
    if (id == null || stored == null || stored.unread == 0) return;
    // In one that only came with a copy, this device has read nothing itself.
    _direct.readUpTo(id, max(stored.number, _newestShown));
  }

  // Who is in it.

  @override
  Future<void> accept() => _direct.act(() async {
    await _direct.api.accept(_there.id);
    await _askServer();
  });

  @override
  Future<void> decline() => _direct.act(() async {
    final line = _there;
    if (isGroup) return _leave(line, keepsMessages: false);
    await _direct.forgetAfter(line, () => _direct.api.decline(line.id));
  });

  /// Changes the group, and waits until the server took that.
  Future<void> _change(
    Future<void> Function(MessageStore store, LineSync line) change,
  ) => _direct.act(() async {
    final line = _there;
    await change(_direct.store, line);
    await line.sync();
  });

  @override
  Future<void> add(Set<String> userIds) => _change((store, line) async {
    // Someone who left can still be in the list of a restored server. Then they wait here, and
    // it refuses to be asked for them.
    final offered = await _direct.api.packages(
      line.id,
      userIds.difference({...?line.server?.people}),
    );
    await store.add(
      conversation: line.id,
      devices: [
        for (final one in offered)
          if (userIds.contains(one.identity.split(':').first)) one,
      ],
    );
  });

  @override
  Future<void> takeOut(String userId) => _change(
    (store, line) => store.takeOut(conversation: line.id, userId: userId),
  );

  @override
  Future<void> leave({required bool keepsMessages}) =>
      _direct.act(() => _leave(_there, keepsMessages: keepsMessages));

  Future<void> _leave(LineSync line, {required bool keepsMessages}) async {
    if (line.isGone) {
      if (!keepsMessages) await _direct.forgetAfter(line, () async {});
      return;
    }
    Future<void> leave() async {
      if (_stored?.state == ConversationState.open) {
        await _direct.store.leave(conversation: line.id);
        await line.sync();
        if (line.isGone) return;
        throw ApiException.offline;
      }
      await _direct.api.leaveLost(line.id, randomId());
    }

    if (keepsMessages) {
      await leave();
      line.isGone = true;
      return refresh();
    }
    await _direct.forgetAfter(line, leave);
  }

  @override
  Future<void> emptyHere() => _direct.act(() async {
    await _direct.store.empty(conversation: _there.id);
    _direct.run(_direct.files.look);
    await refresh();
  });

  /// Ends what is recorded here.
  void throwVoiceAway() {
    final thrown = voiceDraft.value;
    voiceDraft.value = null;
    thrown?.stop();
    thrown?.dispose();
  }

  /// It is gone from this device too.
  void wasDropped() {
    _isDropped = true;
    entries = const [];
    _waiting = const [];
    _stored = null;
    _members = const [];
    notifyListeners();
  }

  // Who can read it.

  DirectDevice _deviceOf(ConversationMember member) {
    final [user, session] = member.identity.split(':');
    return DirectDevice(
      userId: user,
      deviceKey: base64Encode(member.deviceKey),
      trust: switch (member.standing) {
        DeviceStanding.verified || DeviceStanding.own => DirectTrust.verified,
        DeviceStanding.confirmed => DirectTrust.confirmed,
        DeviceStanding.notCompared => DirectTrust.notCompared,
        DeviceStanding.returned => DirectTrust.returned,
        DeviceStanding.allowed ||
        DeviceStanding.unvouched ||
        DeviceStanding.onlyCodes ||
        DeviceStanding.ownUnknown => DirectTrust.nobody,
      },
      isMine: user == _direct.me,
      isThis: member.identity == _direct.ownIdentity,
      name: user == _direct.me ? _direct.nameOfOwn(session) : '',
    );
  }

  ConversationMember? _memberOf(DirectDevice device) => _members
      .where(
        (one) =>
            one.identity.startsWith('${device.userId}:') &&
            base64Encode(one.deviceKey) == device.deviceKey,
      )
      .firstOrNull;

  @override
  List<DirectDevice> get devices => [..._members.map(_deviceOf)];

  /// Whether it holds back sending until the person decides.
  static bool isUnknown(ConversationMember member) => switch (member.standing) {
    DeviceStanding.ownUnknown ||
    DeviceStanding.returned ||
    DeviceStanding.unvouched ||
    DeviceStanding.onlyCodes => true,
    _ => false,
  };

  @override
  DirectHold? get hold {
    final line = this.line;
    if (line == null) {
      return switch (_firstTrouble) {
        null => null,
        ApiProblem.notAccepted => const HoldThreeWaiting(),
        _ => const HoldRefused(),
      };
    }
    if (_stored?.state == ConversationState.notPrivate) {
      return const HoldNotPrivate();
    }
    for (final one in _members) {
      if (one.standing == DeviceStanding.ownUnknown) {
        return HoldOwnDevice(_deviceOf(one));
      }
    }
    // Before their devices, which matter only if they stay.
    final returned = {
      for (final one in _members)
        if (one.standing == DeviceStanding.returned)
          one.identity.split(':').first,
    };
    if (returned.isNotEmpty) {
      return HoldReturned([for (final id in returned) _direct.personOf(id)]);
    }
    final unknown = _members.where(isUnknown).toList();
    if (unknown.isNotEmpty) {
      return HoldNewDevice(
        [...unknown.map(_deviceOf)],
        maySendAnyway: unknown.every(
          (one) => one.standing == DeviceStanding.unvouched,
        ),
      );
    }
    return switch (line.trouble) {
      LineTrouble.refused => const HoldRefused(),
      LineTrouble.notAccepted => const HoldThreeWaiting(),
      null => null,
    };
  }

  @override
  DirectCode? codeOf(DirectDevice device) {
    final member = _memberOf(device);
    final code = _codes[member?.identity];
    if (code == null) return null;
    final person = _direct.personOf(device.userId);
    return (name: person.name, username: person.username, code: code);
  }

  @override
  Future<bool> confirmCode(DirectDevice device, DirectCode seen) =>
      _direct.act(() async {
        final line = _there;
        await refresh();
        final member = _memberOf(device);
        if (member == null || codeOf(device) != seen) return false;
        await _direct.store.compared(
          conversation: line.id,
          other: member.identity,
          deviceKey: member.deviceKey,
        );
        if (!device.isMine) {
          await _direct.noteVerified(
            _direct.personOf(device.userId),
            device.deviceKey,
          );
        }
        await refresh();
        _direct.run(line.sync);
        return true;
      });

  @override
  Future<void> sendAnyway(HoldNewDevice hold) => _direct.act(() async {
    final line = _there;
    for (final device in hold.devices) {
      final member = _memberOf(device);
      if (member == null) continue;
      await _direct.store.sendAnyway(
        conversation: line.id,
        other: member.identity,
        deviceKey: member.deviceKey,
      );
    }
    await refresh();
    _direct.run(line.sync);
  });

  @override
  Future<void> letStay(HoldReturned hold) => _direct.act(() async {
    final line = _there;
    for (final person in hold.people) {
      // It counts for all of their devices.
      final member = _members
          .where(
            (one) =>
                one.identity.startsWith('${person.id}:') &&
                one.standing == DeviceStanding.returned,
          )
          .firstOrNull;
      if (member == null) continue;
      await _direct.store.sendAnyway(
        conversation: line.id,
        other: member.identity,
        deviceKey: member.deviceKey,
      );
    }
    await refresh();
    _direct.run(line.sync);
  });

  @override
  Future<void> goOn() => _direct.act(() async {
    final line = _there;
    await _direct.store.tryAgain(conversation: line.id);
    await refresh();
    await line.sync();
  });

  @override
  Future<void> removeUnknown(DirectDevice device) => _change((store, line) {
    final member = _memberOf(device);
    if (member == null) return Future.value();
    return store.removeOwn(
      conversation: line.id,
      sessionIds: [member.identity.split(':').last],
    );
  });
}
