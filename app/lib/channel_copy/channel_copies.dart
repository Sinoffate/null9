import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../api/models.dart';
import '../api/null9_api.dart';
import '../files/file_list.dart' show mayBePicture;
import '../files/file_saver.dart' show markAsFromElsewhere;
import 'copied_files.dart';
import 'copy_places.dart';
import 'pages.dart';

enum CopyStage {
  saving,

  /// There is no connection. It goes on by itself.
  waiting,
  stopped,
  ready,

  /// The person can no longer read the channel.
  shut,
}

/// The copies of channels that this person saves on this device, one of each channel at a
/// time. They go on while the app is open.
class ChannelCopies extends ChangeNotifier {
  ChannelCopies({
    required this._api,
    required this._owner,
    required this._myName,
    required this._nameOf,
    required this.places,
    DateTime Function()? now,
    this._pause,
  }) : _now = now ?? DateTime.now;

  final Null9Api _api;

  /// Which account on which server, because others can use this device too.
  final String _owner;
  final String Function() _myName;
  final String Function(String userId, String serverId) _nameOf;
  final CopyPlaces places;
  final DateTime Function() _now;

  /// Waits in place of a clock, in tests.
  final Future<void> Function(Duration time)? _pause;

  final _copies = <String, ChannelCopy>{};

  /// The channels that are being told right now.
  final _beginning = <String, Future<ChannelCopy>>{};

  /// The channels whose window is open.
  final shown = <String>{};

  /// Copies that stopped by themselves, whether they are ready or not.
  Stream<ChannelCopy> get ended => _ended.stream;
  final _ended = StreamController<ChannelCopy>.broadcast();
  bool _isDisposed = false;

  ChannelCopy? of(String channelId) => _copies[channelId];

  Future<File> _stateOf(String channelId) async {
    final key = sha256.convert(utf8.encode('$_owner $channelId'));
    return File(p.join((await places.stateFolder()).path, '$key.jsonl'));
  }

  /// Finds a copy that was stopped before the app started.
  Future<void> look(String channelId) async {
    if (_copies.containsKey(channelId)) return;
    final ChannelCopy? found;
    try {
      final state = await _stateOf(channelId);
      if (!await state.exists()) return;
      found = await ChannelCopy._read(this, state);
    } on Object {
      // It can't go on then, and its folder is the person's own.
      return;
    }
    if (found == null || _isDisposed || _copies.containsKey(channelId)) return;
    _copies[channelId] = found;
    notifyListeners();
  }

  /// Tells the channel, and only then begins to save it into a new folder in [parent]. Throws
  /// an [ApiException] if the channel can't be told, and a [FileSystemException] if there
  /// can be no folder. The same [nonce] tells the channel once. [hasEnd] is whether [size] has
  /// a last day.
  ///
  /// While there is a copy of [channel] that has not ended, nothing new begins, and this gives
  /// that one.
  Future<ChannelCopy> begin(
    Channel channel, {
    required ({String id, String name}) server,
    required CopySize size,
    required int? largest,
    required bool hasEnd,
    required String parent,
    required String nonce,
  }) => _beginning[channel.id] ??= () async {
    await look(channel.id);
    if (_copies[channel.id] case final copy? when !copy.hasEnded) return copy;
    return _begin(
      channel,
      server: server,
      size: size,
      largest: largest,
      hasEnd: hasEnd,
      parent: parent,
      nonce: nonce,
    );
  }().whenComplete(() => unawaited(_beginning.remove(channel.id)));

  Future<ChannelCopy> _begin(
    Channel channel, {
    required ({String id, String name}) server,
    required CopySize size,
    required int? largest,
    required bool hasEnd,
    required String parent,
    required String nonce,
  }) async {
    final began = _now();
    final folder = await _newFolder(parent, folderName(channel.name, began));
    final Message line;
    final File state;
    try {
      state = await _stateOf(channel.id);
      line = await _api.announceCopy(channel.id, nonce: nonce);
    } on Object {
      await folder.delete().then((_) {}, onError: (_) {});
      rethrow;
    }
    final copy = ChannelCopy._(
      this,
      state,
      _Begun(
        channelId: channel.id,
        channel: channel.name,
        topic: channel.topic,
        serverId: server.id,
        server: server.name,
        savedBy: _myName(),
        folder: folder.path,
        at: began,
        size: size,
        largest: largest,
        before: line.seq,
        lastRoot: hasEnd ? size.lastSeq : null,
      ),
    );
    _copies[channel.id] = copy;
    copy._run();
    _changed();
    return copy;
  }

  static Future<Directory> _newFolder(String parent, String name) async {
    await Directory(parent).create(recursive: true);
    for (var number = 1; ; number++) {
      final path = p.join(parent, number == 1 ? name : '$name ($number)');
      if (await FileSystemEntity.type(path, followLinks: false) ==
          FileSystemEntityType.notFound) {
        return Directory(path).create();
      }
    }
  }

  /// Has no more to say of a [copy] that has ended. What is in its folder stays.
  void forget(ChannelCopy copy) {
    if (_copies[copy.channelId] != copy) return;
    _copies.remove(copy.channelId);
    unawaited(copy._dropState());
    notifyListeners();
  }

  void _changed() {
    if (!_isDisposed) notifyListeners();
  }

  /// Stops what runs. It can go on after the next start.
  @override
  void dispose() {
    _isDisposed = true;
    for (final copy in _copies.values) {
      unawaited(copy.stop());
    }
    unawaited(_ended.close());
    super.dispose();
  }
}

/// What a copy began with.
class _Begun {
  const _Begun({
    required this.channelId,
    required this.channel,
    required this.topic,
    required this.serverId,
    required this.server,
    required this.savedBy,
    required this.folder,
    required this.at,
    required this.size,
    required this.largest,
    required this.before,
    required this.lastRoot,
  });

  _Begun.fromJson(Json json)
    : channelId = json['channel_id'] as String,
      channel = json['channel'] as String,
      topic = json['topic'] as String,
      serverId = json['server_id'] as String,
      server = json['server'] as String,
      savedBy = json['saved_by'] as String,
      folder = json['into'] as String,
      at = DateTime.parse(json['at'] as String).toLocal(),
      size = CopySize.fromJson(json['size'] as Json),
      largest = json['largest'] as int?,
      before = json['before'] as int,
      lastRoot = json['last_root'] as int?;

  Json toJson() => {
    'channel_id': channelId,
    'channel': channel,
    'topic': topic,
    'server_id': serverId,
    'server': server,
    'saved_by': savedBy,
    'into': folder,
    'at': at.toUtc().toIso8601String(),
    'size': size.toJson(),
    'largest': largest,
    'before': before,
    'last_root': lastRoot,
  };

  final String channelId;
  final String channel;
  final String topic;
  final String serverId;
  final String server;
  final String savedBy;
  final String folder;
  final DateTime at;
  final CopySize size;
  final int? largest;

  /// The line in the channel that tells of this copy. Nothing after it is saved.
  final int before;

  /// The last message outside of threads, for a copy that ends on some day.
  final int? lastRoot;
}

/// The person stopped it.
class _Stopped implements Exception {
  const _Stopped();
}

/// The person can no longer read the channel.
class _Shut implements Exception {
  const _Shut();
}

/// One copy of a channel, while it is saved and until the person has seen how it ended.
class ChannelCopy {
  ChannelCopy._(this._all, this._state, this._begun);

  final ChannelCopies _all;

  /// Has a line for how it began, and one for each file since.
  final File _state;
  final _Begun _begun;

  /// Whether [_state] has its first line.
  bool _isNoted = false;

  /// How long a copy can go on after it began. The channel was told that day.
  static const goesOnFor = Duration(days: 1);

  static const _pictures = 'pictures', _others = 'files';
  static const _unfinished = 'unfinished.part';

  /// What reading a message costs, in bytes of files, for how far it is.
  static const _messageCost = 2000;

  CopyStage _stage = CopyStage.saving;
  CopyStage get stage => _stage;
  bool get isRunning =>
      _stage == CopyStage.saving || _stage == CopyStage.waiting;

  /// Whether nothing more comes, for good or bad.
  bool get hasEnded => _stage == CopyStage.ready || _stage == CopyStage.shut;

  /// Why it stopped, if the person did not do that.
  String? problem;

  final _messages = <Message>[];
  final _replies = <String, List<Message>>{};
  List<Pin>? _pins;
  List<Decision> _decisions = const [];

  /// Whether all messages are here. Then only files are missing.
  bool _hasMessages = false;

  final _files = <String, CopiedFile>{};
  final _names = {_pictures: FileNames(), _others: FileNames()};

  int messagesDone = 0;
  int picturesDone = 0;
  int othersDone = 0;
  int _bytesDone = 0;
  int _bytesOfThis = 0;

  /// How far it was before the app started again, in percent.
  int _reached = 0;

  Completer<void> _stopping = Completer();
  Future<void>? _running;
  final _clock = Stopwatch();
  double _shareAtStart = 0;
  Timer? _news;

  String get channelId => _begun.channelId;
  String get channelName => _begun.channel;
  String get folder => _begun.folder;
  CopySize get size => _begun.size;
  int get leftOut => _begun.size.leftOut;

  /// Files that were deleted meanwhile, or could not be read.
  int get missing => _files.values
      .where(
        (one) => switch (one) {
          MissingFile(why: WhyMissing.gone || WhyMissing.unreadable) => true,
          _ => false,
        },
      )
      .length;

  /// What the files here take.
  int get bytes => _bytesDone;

  double get _share {
    final all = size.messages * _messageCost + size.bytes;
    final done = messagesDone * _messageCost + _bytesDone + _bytesOfThis;
    return all == 0 ? 0 : min(done / all, 1);
  }

  int get percent => _stage == CopyStage.ready
      ? 100
      : max(_reached, (_share * 100).floor()).clamp(0, 99);

  /// Null while nobody can say.
  int? get minutesLeft {
    final done = _share - _shareAtStart;
    if (!isRunning || _clock.elapsed.inSeconds < 5 || done < 0.02) return null;
    return (_clock.elapsed.inSeconds * (1 - _share) / done / 60).ceil();
  }

  bool get mayGoOn =>
      _stage == CopyStage.stopped &&
      _all._now().difference(_begun.at) < goesOnFor;

  /// Completes when it stops for any reason.
  Future<void> get whenDone => _running ?? Future.value();

  static Future<ChannelCopy?> _read(ChannelCopies all, File state) async {
    final lines = [
      for (final line in await state.readAsLines())
        // The last one can be cut off.
        ?_asJson(line),
    ];
    if (lines.isEmpty) return null;
    final copy = ChannelCopy._(all, state, _Begun.fromJson(lines.first));
    copy
      .._stage = CopyStage.stopped
      .._isNoted = true;
    for (final line in lines.skip(1)) {
      switch (line) {
        case {'percent': final int percent}:
          copy._reached = percent;
        case {'file': final String id, 'missing': final String why}:
          if (WhyMissing.values.asNameMap()[why] case final why?) {
            copy._files[id] = MissingFile(why);
          }
        case {
              'file': final String id,
              'folder': final String folder,
              'name': final String name,
            }
            when copy._names.containsKey(folder) &&
                name == p.basename(name) &&
                name == p.windows.basename(name) &&
                name != '..' &&
                name != '.':
          final file = File(p.join(copy.folder, folder, name));
          if (!await file.exists()) continue;
          copy._names[folder]!.take(name);
          copy._files[id] = SavedFile(
            folder,
            name,
            await FileKind.ofFile(file),
          );
          copy._bytesDone += await file.length();
      }
    }
    return copy;
  }

  static Json? _asJson(String line) {
    try {
      return jsonDecode(line) as Json;
    } on Object {
      return null;
    }
  }

  Future<void> _note(Json line, {bool isFirst = false}) => _state.writeAsString(
    '${jsonEncode(line)}\n',
    mode: isFirst ? FileMode.write : FileMode.append,
    flush: true,
  );

  Future<void> _dropState() =>
      _state.delete().then((_) {}, onError: (Object _) {});

  void _run() => _running = _save();

  /// Goes on after a stop, with what was there when it began. The channel is not told again.
  void goOn() {
    if (!mayGoOn) return;
    _stopping = Completer();
    _run();
  }

  /// Stops it, with pages of what is there.
  Future<void> stop() async {
    if (!isRunning) return;
    if (!_stopping.isCompleted) _stopping.complete();
    await _running;
  }

  /// Deletes what is there, but nothing that someone else put there.
  Future<void> throwAway() async {
    await stop();
    final here = Directory(folder);
    Future<void> drop(FileSystemEntity one) =>
        one.delete().then((_) {}, onError: (Object _) {});
    await _dropPages(folder);
    await drop(File(p.join(folder, _unfinished)));
    for (final file in _files.values.whereType<SavedFile>()) {
      await drop(File(p.join(folder, file.folder, file.name)));
    }
    for (final name in _names.keys) {
      await drop(Directory(p.join(folder, name)));
    }
    await drop(here);
    await _dropState();
    _all.forget(this);
  }

  void _become(CopyStage stage) {
    if (_stage == stage) return;
    _stage = stage;
    _all._changed();
  }

  /// Tells of it a few times a second, and always of the last step.
  void _progress() => _news ??= Timer(const Duration(milliseconds: 200), () {
    _news = null;
    _all._changed();
  });

  void _checkStop() {
    if (_stopping.isCompleted) throw const _Stopped();
  }

  Future<void> _save() async {
    problem = null;
    _shareAtStart = _share;
    _clock
      ..reset()
      ..start();
    _become(CopyStage.saving);
    var end = CopyStage.stopped;
    try {
      if (!_isNoted) {
        await _note(_begun.toJson(), isFirst: true);
        _isNoted = true;
      }
      if (!_hasMessages) await _readMessages();
      await _readFiles();
      await _writePages(isWhole: true);
      end = CopyStage.ready;
    } on _Stopped {
      // The person knows why.
    } on _Shut {
      end = CopyStage.shut;
    } on ApiException catch (error) {
      problem = error.message;
    } on FileSystemException {
      problem = "The folder can't be written. The disk may be full.";
    } on Object catch (error, stack) {
      // Never leave it saying that it goes on.
      problem = 'Something went wrong in Null9.';
      Zone.current.handleUncaughtError(error, stack);
    }
    _bytesOfThis = 0;
    try {
      if (end != CopyStage.ready) await _writePages(isWhole: false);
      if (end == CopyStage.stopped && _isNoted) {
        await _note({'percent': percent});
      }
    } on FileSystemException {
      problem ??= "The folder can't be written. The disk may be full.";
    }
    if (end != CopyStage.stopped) await _dropState();
    _clock.stop();
    _news?.cancel();
    _news = null;
    _become(end);
    if (!_stopping.isCompleted && !_all._isDisposed) _all._ended.add(this);
  }

  /// Asks until there is an answer that counts.
  Future<T> _ask<T>(Future<T> Function() ask) async {
    var refusals = 0;
    for (var tries = 0; ; tries++) {
      _checkStop();
      try {
        final answer = await ask();
        if (_stage == CopyStage.waiting) _become(CopyStage.saving);
        return answer;
      } on ApiException catch (error) {
        switch (error.problem) {
          case ApiProblem.offline || ApiProblem.notReady || ApiProblem.notNull9:
            _become(CopyStage.waiting);
          case ApiProblem.tooFast:
            break;
          case ApiProblem.refused when ++refusals < 3:
            break;
          default:
            rethrow;
        }
      }
      await _wait(Duration(seconds: min(30, 2 << min(tries, 4))));
    }
  }

  Future<void> _wait(Duration time) async {
    if (_all._pause case final pause?) {
      await pause(time);
      return _checkStop();
    }
    final over = Completer<void>();
    final timer = Timer(time, over.complete);
    await Future.any([over.future, _stopping.future]);
    timer.cancel();
    _checkStop();
  }

  /// The same for something in the channel itself.
  Future<T> _askChannel<T>(Future<T> Function() ask) async {
    try {
      return await _ask(ask);
    } on ApiException catch (error) {
      if (_isRefusal(error)) throw const _Shut();
      rethrow;
    }
  }

  static bool _isRefusal(ApiException error) =>
      error.problem == ApiProblem.notFound ||
      error.problem == ApiProblem.forbidden;

  Future<void> _readMessages() async {
    _messages.clear();
    _replies.clear();
    messagesDone = 0;
    final last = _begun.lastRoot ?? _begun.before - 1;
    var after = (size.firstSeq ?? _begun.before) - 1;
    for (var hasMore = after < last; hasMore;) {
      final page = await _askChannel(
        () => _all._api.messages(channelId, after: after, limit: 100),
      );
      final fresh = [
        for (final message in page.messages)
          if (message.seq > after && message.seq <= last) message,
      ];
      for (final message in fresh) {
        _messages.add(message);
        if (!message.isDeleted) messagesDone++;
        if (message.replyCount > 0) await _readThread(message);
        _checkStop();
        _progress();
      }
      hasMore = page.hasMore && fresh.length == page.messages.length;
      if (fresh.isEmpty) break;
      after = fresh.last.seq;
    }
    _pins = await _readPins();
    _decisions = await _readDecisions();
    _hasMessages = true;
  }

  Future<void> _readThread(Message root) async {
    final found = _replies[root.id] = [];
    var after = root.seq;
    for (var hasMore = true; hasMore;) {
      final MessagePage page;
      try {
        page = await _ask(
          () => _all._api.replies(root.id, after: after, limit: 100),
        );
      } on ApiException catch (error) {
        // The thread is gone, or the channel. The next page tells.
        if (_isRefusal(error)) return;
        rethrow;
      }
      final fresh = [
        for (final reply in page.messages)
          if (reply.seq > after && reply.seq < _begun.before) reply,
      ];
      found.addAll(fresh);
      messagesDone += fresh.where((one) => !one.isDeleted).length;
      hasMore = page.hasMore && fresh.length == page.messages.length;
      if (fresh.isEmpty) break;
      after = fresh.last.seq;
    }
  }

  /// None from a server that is too old for them.
  Future<List<Pin>> _readPins() async {
    try {
      return await _ask(() => _all._api.pins(channelId));
    } on ApiException catch (error) {
      if (_isRefusal(error)) return const [];
      rethrow;
    }
  }

  /// Those from before this began. What is left of one without its message counts if it was
  /// marked in the time that is saved. None from a server that is too old for them.
  Future<List<Decision>> _readDecisions() async {
    final found = <Decision>[];
    final first = size.firstSeq ?? _begun.before;
    final last = _begun.lastRoot ?? _begun.before;
    for (int? before = _begun.before; before != null;) {
      final DecisionPage page;
      try {
        final older = before;
        page = await _ask(() => _all._api.decisions(channelId, before: older));
      } on ApiException catch (error) {
        if (_isRefusal(error)) return found;
        rethrow;
      }
      for (final one in page.decisions) {
        if (one.message != null || one.seq >= first && one.seq <= last) {
          found.add(one);
        }
      }
      before = page.hasMore ? page.decisions.lastOrNull?.seq : null;
    }
    return found;
  }

  /// Those of all messages that are here, each once.
  List<SharedFile> get _wanted => {
    for (final root in _messages)
      for (final message in [root, ...?_replies[root.id]])
        if (!message.isDeleted)
          for (final file in message.files) file.id: file,
  }.values.toList();

  Future<void> _readFiles() async {
    picturesDone = othersDone = 0;
    void count(SharedFile file) =>
        mayBePicture(file) ? picturesDone++ : othersDone++;
    for (final file in _wanted) {
      _checkStop();
      // One that was saved before someone cleared it stays.
      if (file.isCleared && _files[file.id] is! SavedFile) {
        _files[file.id] = const MissingFile(WhyMissing.cleared);
        continue;
      }
      final largest = _begun.largest;
      if (largest != null && file.size > largest) {
        _files[file.id] = const MissingFile(WhyMissing.tooLarge);
        continue;
      }
      switch (_files[file.id]) {
        case SavedFile(:final folder, :final name)
            when !await File(p.join(this.folder, folder, name)).exists():
          _files.remove(file.id);
          _bytesDone -= file.size;
        case SavedFile():
          count(file);
          continue;
        case MissingFile():
          continue;
        case null:
      }
      _files[file.id] = await _readFile(file);
      _bytesOfThis = 0;
      if (_files[file.id] is SavedFile) {
        _bytesDone += file.size;
        count(file);
      }
      _progress();
    }
  }

  Future<CopiedFile> _readFile(SharedFile file) async {
    final part = File(p.join(folder, _unfinished));
    try {
      await _ask(() async {
        await _all._api.downloadFile(
          file.id,
          part,
          size: file.size,
          onProgress: (received) {
            _checkStop();
            _bytesOfThis = received;
            _progress();
          },
        );
        if (await part.length() != file.size) {
          throw const ApiException(ApiProblem.refused, 'It is not all there.');
        }
      });
      final kind = await FileKind.ofFile(part);
      final into = kind.show == Show.picture ? _pictures : _others;
      if (Platform.isWindows) await markAsFromElsewhere(part.path);
      await Directory(p.join(folder, into)).create();
      final name = await _freeName(into, file.name, kind);
      await part.rename(p.join(folder, into, name));
      await _note({'file': file.id, 'folder': into, 'name': name});
      return SavedFile(into, name, kind);
    } on ApiException catch (error) {
      final WhyMissing why;
      if (_isRefusal(error)) {
        // Either only the file is gone, or the whole channel.
        await _askChannel(() => _all._api.messages(channelId, limit: 1));
        why = WhyMissing.gone;
      } else if (error.problem == ApiProblem.refused) {
        why = WhyMissing.unreadable;
      } else {
        rethrow;
      }
      await _note({'file': file.id, 'missing': why.name});
      return MissingFile(why);
    } finally {
      if (await part.exists()) await part.delete();
    }
  }

  /// The person can put files of their own into the folder meanwhile.
  Future<String> _freeName(String into, String name, FileKind kind) async {
    while (true) {
      final free = _names[into]!.nameFor(name, kind);
      if (await FileSystemEntity.type(
            p.join(folder, into, free),
            followLinks: false,
          ) ==
          FileSystemEntityType.notFound) {
        return free;
      }
    }
  }

  static final _page = RegExp(
    r'^(index|pins|decisions|threads|pictures|files|left-out|\d{4}-\d\d)\.html$',
  );

  static Future<void> _dropPages(String folder) async {
    try {
      await for (final one in Directory(folder).list(followLinks: false)) {
        if (one is File && _page.hasMatch(p.basename(one.path))) {
          await one.delete();
        }
      }
    } on FileSystemException {
      // They may be gone already.
    }
  }

  static final _mention = RegExp('<@([0-9a-f-]{36})>');

  Future<void> _writePages({required bool isWhole}) => _write(folder, (
    begun: _begun,
    messages: _messages,
    replies: _replies,
    pins: _pins ?? const [],
    decisions: _decisions,
    files: _files,
    names: {
      for (final root in _messages)
        for (final message in [root, ...?_replies[root.id]])
          for (final one in _mention.allMatches(message.body))
            one[1]!: _all._nameOf(one[1]!, _begun.serverId),
    },
    isWhole: isWhole,
  ));

  /// Beside the app's own work, because many messages take seconds.
  static Future<void> _write(
    String folder,
    ({
      _Begun begun,
      List<Message> messages,
      Map<String, List<Message>> replies,
      List<Pin> pins,
      List<Decision> decisions,
      Map<String, CopiedFile> files,
      Map<String, String> names,
      bool isWhole,
    })
    it,
  ) => Isolate.run(() async {
    await _dropPages(folder);
    final pages = pagesOf(
      CopyContent(
        channel: it.begun.channel,
        topic: it.begun.topic,
        server: it.begun.server,
        savedBy: it.begun.savedBy,
        savedAt: it.begun.at,
        timeZone: it.begun.at.timeZoneName,
        largest: it.begun.largest,
        messages: it.messages,
        replies: it.replies,
        pins: it.pins,
        decisions: it.decisions,
        files: it.files,
        nameOf: (id) => it.names[id] ?? 'Someone',
        isWhole: it.isWhole,
      ),
    );
    for (final MapEntry(key: name, value: page) in pages.entries) {
      await File(p.join(folder, name)).writeAsString(page);
    }
  });
}
