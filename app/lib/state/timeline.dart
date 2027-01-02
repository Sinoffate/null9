import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../random_id.dart';
import '../files/outgoing_file.dart';
import '../free_times/free_draft.dart';
import '../players/players_draft.dart';
import '../forms/channel_form.dart';
import '../polls/poll_draft.dart';
import '../voice_messages/voice_draft.dart';
import 'slow_wait.dart';

/// A message on its way to the server.
class PendingMessage {
  PendingMessage(
    this.body, {
    this.files = const [],
    this.comesBack = false,
    this.asksAi = false,
  }) : nonce = randomId(),
       createdAt = DateTime.now();

  final String body;
  final List<OutgoingFile> files;

  /// Whether it goes back to where it was written if slow mode does not let it through.
  final bool comesBack;

  /// Whether the AI of the host should answer it.
  final bool asksAi;

  /// Lets the server recognise a message that is sent again.
  final String nonce;
  final DateTime createdAt;

  /// The server could not take it yet. It is sent once that works again.
  bool isWaiting = false;

  /// Why the server refused it.
  String? problem;

  /// How much of [files] the server has, from 0 to 1, while they are on their way.
  double? progress;

  bool get isUploading => files.any((file) => !file.isUploaded);

  /// The person took it back.
  bool _isDiscarded = false;

  static String newNonce() => randomId();
}

class _Discarded implements Exception {
  const _Discarded();
}

/// The messages of one text channel or one thread, oldest first.
class Timeline extends ChangeNotifier {
  Timeline.channel(this._api, this.channelId, {SlowWait? wait})
    : root = null,
      wait = wait ?? SlowWait(() => 0);
  Timeline.thread(this._api, Message this.root, {SlowWait? wait})
    : channelId = root.channelId,
      wait = wait ?? SlowWait(() => 0);

  final Null9Api _api;

  /// Hears of each message that this device sent here.
  void Function(Message sent)? onSent;
  final String channelId;

  /// The slow mode of the channel. Whoever made it puts it away.
  final SlowWait wait;

  /// The message that started the thread, if this is one.
  Message? root;

  List<Message> _messages = const [];
  List<Message> get messages => _messages;

  final List<PendingMessage> _pending = [];
  List<PendingMessage> get pending => List.unmodifiable(_pending);

  final List<PendingMessage> _slowed = [];

  /// Messages that slow mode did not let through, to be written again. Each comes once.
  List<PendingMessage> takeSlowed() {
    if (_slowed.isEmpty) return const [];
    final slowed = [..._slowed];
    _slowed.clear();
    return slowed;
  }

  /// What someone started to write here, and the files they added.
  String draft = '';
  final draftFiles = ValueNotifier(const <OutgoingFile>[]);

  /// Why the server did not roll the dice in [draft].
  final rollProblem = ValueNotifier<String?>(null);

  /// The poll that someone started to make here.
  PollDraft draftPoll = PollDraft();

  /// The same for a question about when people are free.
  FreeDraft draftFree = FreeDraft();

  /// The same for asking for players.
  PlayersDraft draftPlayers = PlayersDraft();

  /// The files that someone added to a form here, by the id of their field.
  final Map<String, OutgoingFile> formFiles = {};

  /// The voice message that someone records here, until it is sent or thrown away.
  final voiceDraft = ValueNotifier<VoiceDraft?>(null);

  bool isLoaded = false;
  bool hasOlder = false;

  /// Whether what is here may be out of date.
  bool needsLoad = true;
  ApiException? problem;

  /// Why older messages could not be loaded. Nothing tries again until asked.
  ApiException? olderProblem;

  /// The message that someone asked to see, among those around it.
  Message? target;

  /// A question that the AI could not take, and why. Whoever shows this puts it back into the
  /// field, where the person can wait with it.
  ({PendingMessage message, ApiException error})? refused;

  /// The messages that an answer of the AI was given, while someone looks at those.
  Set<String> get marked => _marked;
  Set<String> _marked = const {};
  set marked(Set<String> ids) {
    _marked = ids;
    notifyListeners();
  }

  /// Whether there are newer messages than these. Only after [loadAround].
  bool hasNewer = false;

  /// Why newer messages could not be loaded. Nothing tries again until asked.
  ApiException? newerProblem;

  /// What arrived live during a request. It is newer than the answer.
  final Map<String, Message> _sinceRequest = {};
  int _requests = 0;

  /// Counts the loads. Answers from before the latest one no longer fit.
  int _load = 0;
  bool _isLoadingOlder = false;
  bool _isLoadingNewer = false;
  bool _isDisposed = false;
  Future<void> _sending = Future.value();
  Timer? _retryTimer;
  Timer? _loadTimer;
  static const _pause = Duration(seconds: 10);

  /// Loads the newest messages, replacing what is there. Tries again by itself
  /// if the server could not answer.
  Future<void> load() {
    _loadTimer?.cancel();
    _load++;
    needsLoad = true;
    return _request(null);
  }

  Future<void> loadOlder() async {
    if (_isLoadingOlder ||
        !hasOlder ||
        _messages.isEmpty ||
        olderProblem != null) {
      return;
    }
    _isLoadingOlder = true;
    await _request(_messages.first.seq);
    _isLoadingOlder = false;
  }

  Future<void> retryOlder() {
    olderProblem = null;
    notifyListeners();
    return loadOlder();
  }

  /// Shows [target], with the messages before and after it. Throws an
  /// [ApiException] if they can't be loaded.
  Future<void> loadAround(Message target) async {
    if (isLoaded &&
        !needsLoad &&
        _messages.any((message) => message.id == target.id)) {
      this.target = target;
      return notifyListeners();
    }
    _loadTimer?.cancel();
    final load = ++_load;
    needsLoad = true;
    _requests++;
    try {
      final older = await _page(before: target.seq + 1);
      final newer = await _page(after: target.seq);
      if (load != _load) return;
      _messages = [...older.messages, ...newer.messages];
      hasOlder = older.hasMore;
      hasNewer = newer.hasMore;
      this.target = target;
      isLoaded = true;
      needsLoad = false;
      problem = olderProblem = newerProblem = null;
      _sinceRequest.values.forEach(_put);
    } on ApiException {
      if (load == _load && !_isDisposed) unawaited(this.load());
      rethrow;
    } finally {
      _endRequest();
    }
  }

  Future<void> loadNewer() async {
    if (_isLoadingNewer || !hasNewer || newerProblem != null) return;
    _isLoadingNewer = true;
    final load = _load;
    _requests++;
    try {
      final page = await _page(after: _messages.last.seq);
      if (load != _load) return;
      hasNewer = page.hasMore;
      _messages = [..._messages, ...page.messages];
      _sinceRequest.values.forEach(_put);
    } on ApiException catch (error) {
      if (load == _load) newerProblem = error;
    } finally {
      _isLoadingNewer = false;
      _endRequest();
    }
  }

  Future<void> retryNewer() {
    newerProblem = null;
    notifyListeners();
    return loadNewer();
  }

  Future<MessagePage> _page({int? before, int? after}) => switch (root) {
    final root? => _api.replies(root.id, before: before, after: after),
    null => _api.messages(channelId, before: before, after: after),
  };

  void _endRequest() {
    if (--_requests == 0) _sinceRequest.clear();
    notifyListeners();
  }

  Future<void> _request(int? before) async {
    final load = _load;
    _requests++;
    try {
      final page = await _page(before: before);
      if (load != _load) return;
      hasOlder = page.hasMore;
      _messages = [...page.messages, if (before != null) ..._messages];
      if (before == null) {
        isLoaded = true;
        needsLoad = false;
        hasNewer = false;
        target = null;
        problem = olderProblem = newerProblem = null;
      }
      _sinceRequest.values.forEach(_put);
    } on ApiException catch (error) {
      if (load != _load) return;
      if (before != null) {
        olderProblem = error;
      } else {
        problem = error;
        if (error.isPassing && !_isDisposed) {
          _loadTimer = Timer(_pause, this.load);
        }
      }
    } finally {
      _endRequest();
    }
  }

  /// Takes in a message that is new or has changed.
  void apply(Message message) {
    if (_requests > 0) _sinceRequest[message.id] = message;
    _pending.removeWhere((pending) => pending.nonce == message.nonce);
    if (message.id == root?.id) root = message;
    if (isLoaded) _put(message);
    notifyListeners();
  }

  void _put(Message message) {
    if (message.threadRootId != root?.id) return;
    final at = _messages.indexWhere((known) => known.seq >= message.seq);
    final isKnown = at >= 0 && _messages[at].id == message.id;
    if (message.isDeleted && message.replyCount == 0) {
      if (isKnown) _messages = [..._messages]..removeAt(at);
    } else if (isKnown) {
      _messages = [..._messages]..[at] = message;
    } else if (at < 0 ? !hasNewer : at > 0 || !hasOlder) {
      _messages = [..._messages]
        ..insert(at < 0 ? _messages.length : at, message);
    }
  }

  /// Adds [reply] to the count under the message it answers.
  void noteReply(Message reply) {
    final started = root;
    if (started != null) {
      if (reply.threadRootId == started.id) {
        root = started.withReply(reply);
        notifyListeners();
      }
      return;
    }
    for (final message in _messages) {
      if (message.id == reply.threadRootId) {
        return apply(message.withReply(reply));
      }
    }
  }

  /// With [comesBack], [takeSlowed] has it if the server says to wait. Otherwise it stays
  /// here as refused.
  Future<void> send(
    String body, {
    List<OutgoingFile> files = const [],
    bool comesBack = false,
    bool asksAi = false,
  }) {
    _pending.add(
      PendingMessage(body, files: files, comesBack: comesBack, asksAi: asksAi),
    );
    wait.start();
    notifyListeners();
    return sendWaiting();
  }

  /// The dice that this person asked for last, until the server has rolled them.
  ({String dice, String nonce})? _asked;

  /// Has the server roll [dice] in a message. Throws an [ApiException] if it did not. The same
  /// dice again then ask for the same roll, because only the answer may have been lost.
  Future<void> roll(String dice) async {
    final asked = _asked = _asked?.dice == dice
        ? _asked!
        : (dice: dice, nonce: randomId());
    try {
      final sent = await _api.sendRoll(
        channelId,
        dice: dice,
        nonce: asked.nonce,
        threadRootId: root?.id,
      );
      if (_asked == asked) _asked = null;
      if (_isDisposed) return;
      apply(sent);
      if (root != null) noteReply(sent);
    } on ApiException catch (error) {
      if (!error.isPassing && _asked == asked) _asked = null;
      rethrow;
    }
  }

  /// Sends [draftPoll] with this [question] and starts a new one. Throws an [ApiException]
  /// if that fails, and then keeps the draft.
  Future<void> sendPoll(String question) async {
    final draft = draftPoll;
    final sent = await _api.send(
      channelId,
      body: question,
      nonce: draft.nonce,
      threadRootId: root?.id,
      poll: draft.poll,
    );
    if (draftPoll == draft) draftPoll = PollDraft();
    if (_isDisposed) return;
    apply(sent);
    if (root != null) noteReply(sent);
  }

  /// Asks when people are free with [draftFree], as [sendPoll] does. [title] says what for.
  Future<void> sendFreeTimes(String title) async {
    final draft = draftFree;
    final sent = await _api.send(
      channelId,
      body: title,
      nonce: draft.nonce,
      threadRootId: root?.id,
      freeTimes: draft.asked,
    );
    if (draftFree == draft) draftFree = FreeDraft();
    if (_isDisposed) return;
    apply(sent);
    if (root != null) noteReply(sent);
  }

  /// Asks for players with [draftPlayers], as [sendPoll] does. A thread has none.
  Future<void> sendPlayers() async {
    final draft = draftPlayers;
    final sent = await _api.send(
      channelId,
      body: draft.game.trim(),
      nonce: draft.nonce,
      players: draft.ask,
    );
    if (draftPlayers == draft) draftPlayers = PlayersDraft();
    if (!_isDisposed) apply(sent);
  }

  /// Sends a filled in [form], and first the [files] that belong in it, by the ids of their
  /// fields. Throws an [ApiException] or a [FileSystemException] if that fails. The files that
  /// arrived need not go again then.
  Future<void> sendForm(
    FilledIn form, {
    required Map<String, OutgoingFile> files,
    required String nonce,
  }) async {
    await _upload(PendingMessage('', files: [...files.values]));
    final sent = await _api.send(
      channelId,
      body: '',
      nonce: nonce,
      form: (
        id: form.id,
        version: form.version,
        answers: {
          ...form.answers,
          for (final MapEntry(:key, :value) in files.entries) key: value.id!,
        },
      ),
    );
    if (!_isDisposed) apply(sent);
  }

  Future<void> retry(PendingMessage message) {
    message.problem = null;
    return sendWaiting();
  }

  /// Takes a message back, also while its files are on their way.
  void discard(PendingMessage message) {
    message._isDiscarded = true;
    if (message.problem == null) wait.stop();
    _pending.remove(message);
    unawaited(_forget(message));
    notifyListeners();
  }

  /// Tells the server to drop files that no message will have. If that fails, the
  /// server drops them after a day.
  Future<void> _forget(PendingMessage message) async {
    // All at once, because the files may go with another message next.
    final ids = [for (final file in message.files) ?file.id];
    for (final file in message.files) {
      file
        ..id = null
        ..isUploaded = false;
    }
    for (final id in ids) {
      try {
        await _api.cancelFile(id);
      } on ApiException {
        // Nothing depends on it.
      }
    }
  }

  Future<void> _upload(PendingMessage message) async {
    final all = message.files.fold(0, (sum, file) => sum + file.size);
    var done = 0;
    for (final file in message.files) {
      if (file.gifId case final gif? when !file.isUploaded) {
        file.id = await _api.shareGif(channelId, gif);
        file.isUploaded = true;
      }
      if (!file.isUploaded) {
        // An upload that broke off starts over as a new file, because the server may
        // still be waiting for the rest of the old one.
        if (file.id case final old?) {
          try {
            await _api.cancelFile(old);
          } on ApiException catch (error) {
            if (error.isPassing) rethrow;
          }
          file.id = null;
        }
        final id = file.id = await _api.announceFile(
          channelId,
          name: file.name,
          size: file.size,
        );
        var sent = 0;
        await _api.uploadFile(
          id,
          file.size,
          file.open().map((part) {
            if (message._isDiscarded) throw const _Discarded();
            sent += part.length;
            _progress(message, (done + sent) / all);
            return part;
          }),
        );
        file.isUploaded = true;
        if (file.words case final words?) {
          await _waitForWords(message);
          if (words.toSend.isNotEmpty) await _giveWords(id, words.toSend);
        }
      }
      if (message._isDiscarded) throw const _Discarded();
      _progress(message, (done += file.size) / all);
    }
  }

  static const _wordsPatience = Duration(seconds: 3);

  /// Waits until the device read the pictures of a message. It gives up on all of them
  /// together, so that many pictures don't take longer than one.
  Future<void> _waitForWords(PendingMessage message) async {
    final all = [for (final file in message.files) ?file.words];
    final patience = Timer(_wordsPatience, () {
      for (final words in all) {
        words.giveUp();
      }
    });
    await Future.wait([for (final words in all) words.settled]);
    patience.cancel();
  }

  /// Gives the server the words in a picture, so that a search finds it. If that fails, the
  /// picture goes without them. A server from before this knows no words.
  Future<void> _giveWords(String fileId, String words) async {
    try {
      await _api.setPictureWords(fileId, words).timeout(_wordsPatience);
    } on ApiException {
      return;
    } on TimeoutException {
      return;
    }
  }

  /// Listeners hear about every whole percent.
  void _progress(PendingMessage message, double progress) {
    int percent(double? of) => ((of ?? -1) * 100).floor();
    final before = percent(message.progress);
    message
      ..isWaiting = false
      ..progress = progress.clamp(0, 1);
    if (percent(message.progress) != before) notifyListeners();
  }

  /// Sends everything that has not been refused, one after another so that the
  /// order stays.
  Future<void> sendWaiting() => _sending = _sending.then((_) => _sendAll());

  Future<void> _sendAll() async {
    _retryTimer?.cancel();
    while (!_isDisposed) {
      final next = _pending.where((message) => message.problem == null);
      if (next.isEmpty) return;
      final message = next.first;
      try {
        await _upload(message);
        final sent = await _api.send(
          channelId,
          body: message.body,
          nonce: message.nonce,
          threadRootId: root?.id,
          fileIds: [for (final file in message.files) file.id!],
          asksAi: message.asksAi,
        );
        _pending.remove(message);
        wait.start(seq: sent.seq);
        apply(sent);
        if (root != null) noteReply(sent);
        if (!_isDisposed) onSent?.call(sent);
      } on ApiException catch (error) {
        if (error.isPassing) {
          message.progress = null;
          for (final pending in _pending) {
            pending.isWaiting = true;
          }
          if (!_isDisposed) {
            _retryTimer = Timer(_pause, sendWaiting);
          }
          notifyListeners();
          return;
        }
        if (error.problem == ApiProblem.slowMode) {
          wait.refused(error.waitSeconds ?? 0);
          // Without a wait to show, it would come back for no reason that anyone can see.
          if (message.comesBack && wait.isOn) {
            _pending.remove(message);
            await _forget(message);
            _slowed.add(message);
            notifyListeners();
            continue;
          }
        } else {
          wait.stop();
        }
        if (error.code?.startsWith('ai_') ?? false) {
          await _forget(message);
          _pending.remove(message);
          refused = (message: message, error: error);
          notifyListeners();
          continue;
        }
        await _refuse(message, error.message);
      } on _Discarded {
        await _forget(message);
      } on FileSystemException {
        wait.stop();
        await _refuse(message, 'A file could not be read. Is it still there?');
      }
    }
  }

  /// The files go too, so that trying again starts from the beginning.
  Future<void> _refuse(PendingMessage message, String problem) async {
    await _forget(message);
    message
      ..problem = problem
      ..progress = null;
    notifyListeners();
  }

  @override
  void notifyListeners() {
    if (!_isDisposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _retryTimer?.cancel();
    _loadTimer?.cancel();
    voiceDraft.value?.dispose();
    voiceDraft.dispose();
    super.dispose();
  }
}
