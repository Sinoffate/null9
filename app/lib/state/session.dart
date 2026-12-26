import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../api/live_updates.dart';
import '../api/models.dart';
import '../api/null9_api.dart';
import '../api/server_address.dart';
import '../call/call_access.dart';
import '../call/call_service.dart';
import 'timeline.dart';

/// Everything the app knows while someone is signed in, kept up to date live.
class Session extends ChangeNotifier {
  Session({
    required this.address,
    required this.api,
    required this.account,
    required Future<LiveSocket> Function() connectLive,
    required this.calls,
    required void Function() onSignedOut,
  }) {
    api.onSignedOut = onSignedOut;
    _live = LiveUpdates(
      connect: connectLive,
      cursors: () => Map.of(_cursors),
      onUpdate: _onUpdate,
      onSignedOut: onSignedOut,
    );
    calls.state.addListener(_onCallState);
  }

  final ServerAddress address;
  final Null9Api api;
  final CallService calls;
  late final LiveUpdates _live;
  bool _isDisposed = false;

  Account account;

  /// Why nothing could be loaded yet.
  ApiException? problem;
  Timer? _startAgain;

  /// Whether [servers] came from the server yet.
  bool isLoaded = false;
  List<ServerSummary> servers = const [];
  final Map<String, ServerDetails> _details = {};
  final Map<String, Map<String, Member>> _members = {};

  /// The last event seen in each server.
  final Map<String, int> _cursors = {};

  /// Messages that arrived since each server was last asked for, because the
  /// answer may not count them yet.
  final Map<String, List<Message>> _sinceLoad = {};
  final Map<String, Future<void>> _loading = {};
  final Set<String> _loadAgain = {};

  String? _serverId;
  final Map<String, String> _channelIds = {};
  final Map<String, Timeline> _timelines = {};
  Timeline? thread;

  ValueListenable<LiveStatus> get liveStatus => _live.status;

  /// The server on screen. Null until it has loaded, or if there is none.
  ServerDetails? get server => _details[_serverId];
  String? get serverId => _serverId;

  /// The channel on screen.
  Channel? get channel => _channel(server, _channelIds[_serverId]);
  Timeline? get timeline => _timelines[channel?.id];

  static Channel? _channel(ServerDetails? server, String? id) =>
      server?.channels.where((channel) => channel.id == id).firstOrNull;

  bool hasUnread(String serverId) =>
      _details[serverId]?.channels.any((channel) => channel.unread > 0) ??
      false;

  String nameOf(String userId) =>
      _members[_serverId]?[userId]?.displayName ?? 'Someone';

  int get memberCount => _members[_serverId]?.length ?? 0;

  /// The id of the member called [username] on the server on screen.
  String? idOf(String username) => _members[_serverId]?.values
      .where((member) => member.username == username)
      .firstOrNull
      ?.id;

  String? usernameOf(String userId) => _members[_serverId]?[userId]?.username;

  void start() {
    _startAgain?.cancel();
    unawaited(_start());
  }

  Future<void> _start() async {
    try {
      account = await api.me();
      final found = await api.servers();
      if (_isDisposed) return;
      servers = found;
      isLoaded = true;
      for (final server in found) {
        _cursors[server.id] = server.seq;
      }
      _serverId ??= found.firstOrNull?.id;
      problem = null;
      _live.start();
      await Future.wait([for (final server in found) _load(server.id)]);
    } on ApiException catch (error) {
      if (_isDisposed) return;
      problem = error;
      _startAgain = Timer(const Duration(seconds: 10), start);
    }
    notifyListeners();
  }

  /// Connects again now instead of waiting.
  void tryNow() {
    if (problem != null) {
      start();
    } else {
      _live.tryNow();
    }
  }

  /// Loads a server. Asking again while it loads makes it load once more after.
  Future<void> _load(String serverId) {
    if (_loading[serverId] case final loading?) {
      _loadAgain.add(serverId);
      return loading;
    }
    return _loading[serverId] = _loadNow(serverId).whenComplete(() {
      _loading.remove(serverId);
    });
  }

  Future<void> _loadNow(String serverId) async {
    do {
      _loadAgain.remove(serverId);
      _sinceLoad[serverId] = [];
      try {
        final needsMembers = !_members.containsKey(serverId);
        final (details, members) = await (
          api.server(serverId),
          needsMembers ? api.members(serverId) : Future.value(null),
        ).wait;
        if (_isDisposed || !_cursors.containsKey(serverId)) return;
        _details[serverId] = details;
        if (members != null) _setMembers(serverId, members);
        for (final message in _sinceLoad.remove(serverId)!) {
          if (message.seq > details.seq) _count(serverId, message);
        }
        _tidy(serverId);
      } on ParallelWaitError {
        // The live connection asks for it again once it is back.
        _sinceLoad.remove(serverId);
      }
      if (_isDisposed) return;
      notifyListeners();
    } while (_loadAgain.contains(serverId));
  }

  void _setMembers(String serverId, List<Member> members) =>
      _members[serverId] = {for (final member in members) member.id: member};

  Future<void> _loadMembers(String serverId) async {
    try {
      _setMembers(serverId, await api.members(serverId));
      notifyListeners();
    } on ApiException {
      // Names stay as they were.
    }
  }

  /// Drops what is no longer there, and opens a channel if none is.
  void _tidy(String serverId) {
    final details = _details[serverId]!;
    if (_channel(details, _channelIds[serverId]) == null) {
      if (serverId == _serverId) _closeThread();
      final first = details.channels
          .where((channel) => channel.kind == ChannelKind.text)
          .firstOrNull;
      if (first == null) {
        _channelIds.remove(serverId);
      } else {
        _channelIds[serverId] = first.id;
      }
    }
    if (serverId == _serverId) _openTimeline();
    if (_callServerId == serverId && callChannel == null) {
      unawaited(leaveCall());
    }
  }

  void _openTimeline() {
    final open = channel;
    if (open == null || open.kind != ChannelKind.text) return;
    if (!_timelines.containsKey(open.id)) {
      _timelines[open.id] = Timeline.channel(api, open.id)..load();
    } else if (!timeline!.isLoaded) {
      unawaited(timeline!.load());
    }
  }

  void selectServer(String serverId) {
    _closeThread();
    _serverId = serverId;
    if (_details.containsKey(serverId)) {
      _tidy(serverId);
    } else {
      unawaited(_load(serverId));
    }
    notifyListeners();
  }

  void selectChannel(String channelId) {
    _closeThread();
    _channelIds[_serverId!] = channelId;
    _openTimeline();
    notifyListeners();
  }

  void openThread(Message root) {
    _closeThread();
    thread = Timeline.thread(api, root)..load();
    notifyListeners();
  }

  void closeThread() {
    _closeThread();
    notifyListeners();
  }

  void _closeThread() {
    final closing = thread;
    thread = null;
    // Widgets may still listen until the next frame.
    if (closing != null) scheduleMicrotask(closing.dispose);
  }

  void _onUpdate(LiveUpdate update) {
    switch (update) {
      case LiveReady(:final cursors):
        _onReady(cursors);
      case LiveEvent():
        _onEvent(update);
      case LiveResync(:final serverId, :final seq):
        _cursors[serverId] = seq;
        _members.remove(serverId);
        final channels = _details[serverId]?.channels ?? const [];
        for (final channel in channels) {
          unawaited(_timelines[channel.id]?.load());
        }
        if (serverId == _serverId) unawaited(thread?.load());
        unawaited(_load(serverId));
      case LiveJoined(:final serverId, :final seq):
        unawaited(_join(serverId, seq));
      case LiveRemoved(:final serverId):
        _forget(serverId);
      case LiveChannelRead(:final channelId, :final seq):
        for (final server in _details.values) {
          final read = _channel(server, channelId);
          if (read != null && read.readSeq != seq) unawaited(_load(server.id));
        }
    }
  }

  bool _wasReady = false;

  void _onReady(Map<String, int> cursors) {
    for (final MapEntry(key: serverId, value: seq) in cursors.entries) {
      _cursors[serverId] = max(_cursors[serverId] ?? 0, seq);
    }
    // Reads on other devices are not repeated after a lost connection.
    for (final server in servers) {
      if (_wasReady || !_details.containsKey(server.id)) {
        unawaited(_load(server.id));
      }
    }
    _wasReady = true;
    for (final timeline in [..._timelines.values, ?thread]) {
      if (!timeline.isLoaded) unawaited(timeline.load());
      unawaited(timeline.sendWaiting());
    }
  }

  void _onEvent(LiveEvent event) {
    final serverId = event.serverId;
    final isNew = event.seq > (_cursors[serverId] ?? 0);
    if (isNew) _cursors[serverId] = event.seq;
    switch (event.kind) {
      case 'message_created' || 'message_updated':
        final message = event.message;
        if (message == null) return;
        _onMessage(message);
        if (event.kind == 'message_created' && isNew) {
          _sinceLoad[serverId]?.add(message);
          _count(serverId, message);
        }
      case 'member_joined' || 'member_left':
        unawaited(_loadMembers(serverId));
      case _:
        if (event.kind == 'access_changed') unawaited(_loadMembers(serverId));
        if (isNew) unawaited(_load(serverId));
    }
  }

  void _onMessage(Message message) {
    final timeline = _timelines[message.channelId];
    timeline?.apply(message);
    thread?.apply(message);
    if (message.threadRootId == null) return;
    if (message.isDeleted) {
      unawaited(_refreshRoot(message));
    } else if (!message.isEdited) {
      timeline?.noteReply(message);
      thread?.noteReply(message);
    }
  }

  /// Gets the count of replies again after [reply] was deleted.
  Future<void> _refreshRoot(Message reply) async {
    final timelines = [?_timelines[reply.channelId], ?thread];
    final root = [
      for (final timeline in timelines) ...[
        ?timeline.root,
        ...timeline.messages,
      ],
    ].where((message) => message.id == reply.threadRootId).firstOrNull;
    if (root == null) return;
    try {
      final page = await api.messages(
        root.channelId,
        after: root.seq - 1,
        limit: 1,
      );
      for (final fresh in page.messages) {
        if (fresh.id != root.id) continue;
        for (final timeline in timelines) {
          timeline.apply(fresh);
        }
      }
    } on ApiException {
      // The count is right again after the next load.
    }
  }

  static const _mostCounted = 100;

  void _count(String serverId, Message message) {
    final channel = _channel(_details[serverId], message.channelId);
    if (channel == null ||
        message.authorId == account.id ||
        message.threadRootId != null ||
        message.isDeleted ||
        message.seq <= channel.readSeq ||
        message.seq <= _details[serverId]!.seq) {
      return;
    }
    final mentions = message.mentions(account.id) ? 1 : 0;
    _replaceChannel(
      serverId,
      channel.withRead(
        unread: min(channel.unread + 1, _mostCounted),
        mentions: min(channel.mentions + mentions, _mostCounted),
      ),
    );
    notifyListeners();
  }

  void _replaceChannel(String serverId, Channel changed) {
    final old = _details[serverId]!;
    _details[serverId] = old.withChannels([
      for (final channel in old.channels)
        channel.id == changed.id ? changed : channel,
    ]);
  }

  /// The person has seen the newest message of the open channel, and of the
  /// open thread.
  void markRead() {
    final open = channel;
    final newest = timeline?.messages.lastOrNull;
    if (open != null &&
        newest != null &&
        (newest.seq > open.readSeq || open.unread > 0)) {
      _replaceChannel(
        _serverId!,
        open.withRead(readSeq: max(newest.seq, open.readSeq)),
      );
      _ignoreProblems(api.markRead(open.id, newest.seq));
      notifyListeners();
    }
    final reply = thread?.messages.lastOrNull;
    if (reply != null && reply.seq > _threadRead) {
      _threadRead = reply.seq;
      _ignoreProblems(api.markThreadRead(thread!.root!.id, reply.seq));
    }
  }

  int _threadRead = 0;

  void _ignoreProblems(Future<void> request) =>
      unawaited(request.catchError((_) {}, test: (e) => e is ApiException));

  Future<void> _join(String serverId, int seq) async {
    _cursors[serverId] = max(_cursors[serverId] ?? 0, seq);
    await _load(serverId);
    final details = _details[serverId];
    if (details == null || _isDisposed) return;
    if (!servers.any((server) => server.id == serverId)) {
      servers = [...servers, details];
    }
    _serverId ??= serverId;
    if (_serverId == serverId) _tidy(serverId);
    notifyListeners();
  }

  void _forget(String serverId) {
    final gone = _details.remove(serverId);
    servers = [
      for (final server in servers)
        if (server.id != serverId) server,
    ];
    _cursors.remove(serverId);
    _members.remove(serverId);
    _channelIds.remove(serverId);
    if (_serverId == serverId) {
      _closeThread();
      _serverId = servers.firstOrNull?.id;
      _openTimeline();
    }
    if (_callServerId == serverId) unawaited(leaveCall());
    notifyListeners();
    final closing = [
      for (final channel in gone?.channels ?? const <Channel>[])
        ?_timelines.remove(channel.id),
    ];
    scheduleMicrotask(() {
      for (final timeline in closing) {
        timeline.dispose();
      }
    });
  }

  Future<void> createServer(String name) async {
    final made = await api.createServer(name);
    await _join(made.id, made.seq);
    selectServer(made.id);
  }

  Future<void> acceptInvite(String code) async {
    final serverId = await api.acceptInvite(code);
    await _join(serverId, 0);
    selectServer(serverId);
  }

  String? _callServerId;
  String? _callChannelId;
  int? _maxFps;

  /// Changes whenever a call is joined or left.
  int _callAttempt = 0;

  /// The voice channel that this device is in.
  Channel? get callChannel => _channel(_details[_callServerId], _callChannelId);

  /// The most frames a second that the server's owner wants for a share.
  int? get maxFps => _maxFps;

  /// Throws an [ApiException], a [CallAccessException] or a [CallException]
  /// when it does not work out.
  Future<void> joinCall(Channel channel, {required String testKey}) async {
    final serverId = _serverId;
    final attempt = ++_callAttempt;
    // Signing out, leaving or losing the channel can happen during any wait.
    // The microphone must not go live after that.
    bool isOff() =>
        _isDisposed ||
        attempt != _callAttempt ||
        _channel(_details[serverId], channel.id) == null;

    final grant = await api.joinCall(channel.id);
    if (isOff()) return;
    final access = CallAccess.parse(
      server: grant.url,
      token: grant.token,
      testKey: testKey,
    );
    if (_callChannelId != null) {
      _endCall();
      await calls.leave();
      if (isOff()) return;
    }
    _callServerId = serverId;
    _callChannelId = channel.id;
    _maxFps = grant.maxFps;
    notifyListeners();
    try {
      await calls.join(access);
    } on CallException {
      if (isOff()) return;
      _endCall();
      rethrow;
    }
    // Leaving early may have found nothing to close yet.
    if (isOff()) await calls.leave();
  }

  /// Brings the call's channel on screen.
  void showCall() {
    final channelId = _callChannelId;
    if (channelId == null) return;
    if (_serverId != _callServerId) selectServer(_callServerId!);
    selectChannel(channelId);
  }

  Future<void> leaveCall() async {
    _callAttempt++;
    _endCall();
    await calls.leave();
  }

  void _endCall() {
    _callServerId = _callChannelId = null;
    notifyListeners();
  }

  void _onCallState() {
    if (calls.state.value.phase == CallPhase.idle && _callChannelId != null) {
      _endCall();
    }
  }

  @override
  void notifyListeners() {
    if (!_isDisposed) super.notifyListeners();
  }

  @override
  void dispose() {
    if (_isDisposed) return;
    if (_callChannelId != null) unawaited(leaveCall());
    _isDisposed = true;
    calls.state.removeListener(_onCallState);
    _startAgain?.cancel();
    _live.stop();
    for (final timeline in [..._timelines.values, ?thread]) {
      timeline.dispose();
    }
    api.close();
    super.dispose();
  }
}
