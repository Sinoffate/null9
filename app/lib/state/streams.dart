import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../call/call_access.dart';
import '../call/call_service.dart';
import '../call/share_support.dart';
import '../call/streaming.dart';
import 'timeline.dart';

/// What a stream is called. Its title is optional.
String streamTitle(Message stream) => stream.body.isNotEmpty
    ? stream.body
    : "${stream.authorName}'s ${stream.isVideo ? 'video' : 'stream'}";

/// The streams of the servers that the person is on, and the one of this device. The id of
/// a stream is that of the message that its chat hangs from.
class Streams extends ChangeNotifier {
  Streams(
    this._api,
    this._calls, {
    required this._askForPlace,
    required this._onNotice,
  }) {
    _streaming.state.addListener(_onOwn);
  }

  final Null9Api _api;
  final CallService _calls;
  Streaming get _streaming => _calls.streaming;
  final Future<SharePlace?> Function(
    String channelId, {
    required bool withSound,
  })
  _askForPlace;

  /// Says why this device's stream ended by itself.
  final void Function(String notice) _onNotice;

  /// By server. A server that knows no streams has none here.
  final _lists = <String, StreamList>{};
  final _stale = <String>{};
  bool _isDisposed = false;

  /// Null before they have loaded, and for a server that is too old for streams.
  StreamList? of(String? serverId) => _lists[serverId];

  /// Whether [load] would find anything new.
  bool isStale(String serverId) =>
      !_lists.containsKey(serverId) || _stale.contains(serverId);

  /// From now on, what is here about a server may be out of date.
  void miss(String serverId) => _stale.add(serverId);

  /// Drops what is known about a server that the person left.
  void forget(String serverId) {
    _stale.remove(serverId);
    if (_lists.remove(serverId) != null) notifyListeners();
  }

  /// What came live while a list was on its way. The answer may not have it yet.
  final _since = <String, List<Message>>{};

  /// Gets the newest streams of a server.
  Future<void> load(String serverId) async {
    final since = _since[serverId] = [];
    try {
      final page = await _api.streams(serverId);
      if (_isDisposed || _since[serverId] != since) return;
      var list = page;
      for (final message in since) {
        list = list.withMessage(message) ?? list;
      }
      _lists[serverId] = list;
      _stale.remove(serverId);
      notifyListeners();
    } on ApiException catch (error) {
      // An older server has no streams.
      final isOld =
          error.problem == ApiProblem.notFound ||
          error.problem == ApiProblem.notNull9;
      if (!isOld) rethrow;
      _stale.remove(serverId);
    } finally {
      if (_since[serverId] == since) _since.remove(serverId);
    }
  }

  /// Gets more of those that ended.
  Future<void> loadOlder(String serverId) async {
    final list = _lists[serverId];
    if (list == null || !list.hasMore) return;
    final page = await _api.streams(serverId, before: list.ended.last.seq);
    final now = _lists[serverId];
    if (_isDisposed || now == null) return;
    final known = {for (final one in now.ended) one.id};
    _lists[serverId] = StreamList(
      running: now.running,
      ended: [
        ...now.ended,
        for (final one in page.ended)
          if (!known.contains(one.id)) one,
      ],
      hasMore: page.hasMore,
    );
    notifyListeners();
  }

  /// Takes in any message that is new or has changed.
  void apply(String serverId, Message message, {required bool isNew}) {
    _since[serverId]?.add(message);
    final list = _lists[serverId];
    if (list == null) return;
    final changed = isNew || message.isStream
        ? list.withMessage(message)
        : null;
    if (changed == null) return;
    _lists[serverId] = changed;
    notifyListeners();
  }

  /// A stream that is known here.
  Message? find(String id) => [
    for (final list in _lists.values) ...[...list.running, ...list.ended],
  ].where((one) => one.id == id).firstOrNull;

  // The stream of this device

  /// The one that this device started, until the server knows that it is over.
  String? _ownId;

  /// The one that this device's share in a call is.
  String? _sharedId;

  /// Whether to tell followers of the next share in a call. It is chosen for each share, so
  /// that nobody is told by habit.
  bool tellsFollowersOfShare = false;

  /// Whether the next share in a call is the stream that the person planned there. Only if they
  /// said so for that share, because it tells everyone who asked for a reminder.
  bool isSharePlanned = false;

  bool isOnThisDevice(Message stream) =>
      _streaming.state.value.streamId == stream.id || _sharedId == stream.id;

  /// Says that this device shares in the call of [channelId] from now on, so that the share
  /// is on the streams page and has a chat. Null if the server does not take that.
  Future<CallStream?> beginInCall(String serverId, String channelId) async {
    final tellFollowers = tellsFollowersOfShare;
    tellsFollowersOfShare = false;
    final isPlanned = isSharePlanned;
    isSharePlanned = false;
    final Message made;
    try {
      final started = await _api.startStream(
        channelId,
        title: '',
        nonce: PendingMessage.newNonce(),
        tellFollowers: tellFollowers,
        isPlanned: isPlanned,
      );
      made = started.message;
    } on ApiException {
      return null;
    }
    final id = made.id;
    if (_isDisposed) {
      unawaited(_tellEnd(id));
      return null;
    }
    _sharedId = id;
    apply(serverId, made, isNew: true);
    return (
      id: id,
      end: () {
        if (_sharedId == id) _sharedId = null;
        unawaited(_tellEnd(id));
        notifyListeners();
      },
    );
  }

  /// Starts a stream in the voice channel [channelId]. Null if the person chose nothing to
  /// show after all. Throws a [CallException].
  Future<Message?> start(
    String serverId,
    String channelId, {
    required String title,
    required ShareSource source,
    required int frameRate,
    int? width,
    int? height,
    int? maxKbps,
    EncoderChoice encoder = const EncoderChoice(),
    bool withSound = false,
    bool tellFollowers = false,
    bool isPlanned = true,
    PickPart? pickPart,
  }) async {
    final server = _StreamServer(
      this,
      serverId,
      channelId,
      title,
      tellFollowers: tellFollowers,
      isPlanned: isPlanned,
    );
    await _streaming.start(
      source,
      server: server,
      frameRate: frameRate,
      width: width,
      height: height,
      maxKbps: maxKbps,
      encoder: encoder,
      withSound: withSound,
      pickPart: pickPart,
    );
    return _ownId == server.stream?.id ? server.stream : null;
  }

  /// Ends a stream of this person, on any of their devices.
  Future<void> stop(Message stream) async {
    if (_sharedId == stream.id) return _calls.stopShare();
    if (isOnThisDevice(stream)) return _streaming.stop();
    await _api.endStream(stream.id);
  }

  void _onOwn() {
    final state = _streaming.state.value;
    if (!state.isOn) {
      if (_ownId case final id?) {
        _ownId = null;
        unawaited(_tellEnd(id));
      }
      if (state.notice case final notice?) _onNotice(notice);
    }
    notifyListeners();
  }

  /// Without this the server notices by itself after a minute.
  Future<void> _tellEnd(String id) async {
    try {
      await _api.endStream(id);
    } on ApiException {
      // As above.
    }
  }

  @override
  void notifyListeners() {
    if (!_isDisposed) super.notifyListeners();
  }

  @override
  void dispose() {
    unawaited(_streaming.stop());
    _streaming.state.removeListener(_onOwn);
    _isDisposed = true;
    super.dispose();
  }
}

/// One stream of this device, on its way to the server.
class _StreamServer implements StreamServer {
  _StreamServer(
    this._streams,
    this._serverId,
    this.channelId,
    this._title, {
    required this._tellFollowers,
    required this._isPlanned,
  });

  final Streams _streams;
  final String _serverId;
  final String _title;
  final bool _tellFollowers;
  final bool _isPlanned;
  final _nonce = PendingMessage.newNonce();
  Message? stream;

  @override
  final String channelId;

  @override
  Future<StreamPlace> begin() async {
    final StartedStream started;
    try {
      started = await _streams._api.startStream(
        channelId,
        title: _title,
        nonce: _nonce,
        tellFollowers: _tellFollowers,
        isPlanned: _isPlanned,
      );
    } on ApiException catch (error) {
      throw CallException(error.message);
    }
    final made = stream = started.message;
    if (_streams._isDisposed || !_streams._streaming.state.value.isOn) {
      // They changed their mind meanwhile.
      unawaited(_streams._tellEnd(made.id));
      throw const CallException('The stream was stopped.');
    }
    final key = started.serverKey;
    if (key == null) {
      unawaited(_streams._tellEnd(made.id));
      throw const CallException('This server has no keys for streams.');
    }
    _streams
      .._ownId = made.id
      ..apply(_serverId, made, isNew: true);
    return (id: made.id, serverKey: key);
  }

  @override
  Future<SharePlace?> askForPlace({required bool withSound}) =>
      _streams._askForPlace(channelId, withSound: withSound);
}
