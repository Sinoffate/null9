import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../api/null9_api.dart';

/// A message on its way to the server.
class PendingMessage {
  PendingMessage(this.body) : nonce = _uuid(), createdAt = DateTime.now();

  final String body;

  /// Lets the server recognise a message that is sent again.
  final String nonce;
  final DateTime createdAt;

  /// The server could not take it yet. It is sent once that works again.
  bool isWaiting = false;

  /// Why the server refused it.
  String? problem;

  static final _random = Random.secure();

  static String _uuid() {
    final bytes = List.generate(16, (_) => _random.nextInt(256));
    bytes[6] = bytes[6] & 0x0f | 0x40;
    bytes[8] = bytes[8] & 0x3f | 0x80;
    final hex = [for (final b in bytes) b.toRadixString(16).padLeft(2, '0')];
    return [
      for (final (from, to) in const [
        (0, 4),
        (4, 6),
        (6, 8),
        (8, 10),
        (10, 16),
      ])
        hex.sublist(from, to).join(),
    ].join('-');
  }
}

/// The messages of one text channel or one thread, oldest first.
class Timeline extends ChangeNotifier {
  Timeline.channel(this._api, this.channelId) : root = null;
  Timeline.thread(this._api, Message this.root) : channelId = root.channelId;

  final Null9Api _api;
  final String channelId;

  /// The message that started the thread, if this is one.
  Message? root;

  List<Message> _messages = const [];
  List<Message> get messages => _messages;

  final List<PendingMessage> _pending = [];
  List<PendingMessage> get pending => List.unmodifiable(_pending);

  /// What someone started to write here.
  String draft = '';

  bool isLoaded = false;
  bool hasOlder = false;

  /// Whether what is here may be out of date.
  bool needsLoad = true;
  ApiException? problem;

  /// Why older messages could not be loaded. Nothing tries again until asked.
  ApiException? olderProblem;

  /// The message that someone asked to see, among those around it.
  Message? target;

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

  Future<void> send(String body) {
    _pending.add(PendingMessage(body));
    notifyListeners();
    return sendWaiting();
  }

  Future<void> retry(PendingMessage message) {
    message.problem = null;
    return sendWaiting();
  }

  void discard(PendingMessage message) {
    _pending.remove(message);
    notifyListeners();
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
        final sent = await _api.send(
          channelId,
          body: message.body,
          nonce: message.nonce,
          threadRootId: root?.id,
        );
        _pending.remove(message);
        apply(sent);
        if (root != null) noteReply(sent);
      } on ApiException catch (error) {
        if (error.isPassing) {
          for (final pending in _pending) {
            pending.isWaiting = true;
          }
          if (!_isDisposed) {
            _retryTimer = Timer(_pause, sendWaiting);
          }
          notifyListeners();
          return;
        }
        message.problem = error.message;
        notifyListeners();
      }
    }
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
    super.dispose();
  }
}
