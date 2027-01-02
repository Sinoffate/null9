import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import 'models.dart';

/// Everything that was ticked off at once.
typedef AllSeen = ({
  int count,
  List<List<CatchUpEntry>> batches,
  Map<String, CatchUpMark> marks,
});

/// What was meant for the person who is signed in, on every server of the address.
///
/// The server's list and the one on screen are two things. What comes in while someone reads
/// waits, so that nothing moves under the mouse.
class CatchUp extends ChangeNotifier {
  CatchUp(this._api);

  final Null9Api _api;
  bool _isWanted = false;
  bool _isDisposed = false;
  Timer? _soon;
  Timer? _pollEnds;

  /// What the server said last, the newest first.
  List<CatchUpEntry>? _latest;
  Map<String, CatchUpMark> _latestMarks = const {};
  int _pages = 1;
  bool _hasMore = false;

  /// What is on screen, in the pages in which it came.
  List<List<CatchUpEntry>> _shown = const [];

  /// Up to where "All seen" goes. What came in later stays.
  Map<String, CatchUpMark> _marks = const {};

  CatchUpEntry? _ticked;
  Timer? _tickedGoes;
  AllSeen? _allSeen;
  ApiException? _problem;

  /// What was ticked off while the server has not said so yet: up to which `seq`, by the key of
  /// the entry. -1 for what was taken back.
  final Map<String, int> _changing = {};

  bool _isOpen = false;

  /// How far down the page was when the person left it.
  double offset = 0;

  /// How long a tick can be taken back.
  static const undoTime = Duration(seconds: 10);

  /// Whether the server knows this page, as far as this app has heard.
  bool get isKnown =>
      _latest != null ||
      _problem != null && _problem!.problem != ApiProblem.notFound;
  bool get isLoaded => _latest != null;
  ApiException? get problem => _problem;
  bool get hasMore => _hasMore;
  List<List<CatchUpEntry>> get batches => _shown;

  /// The entry that can still be brought back. It keeps its place in [batches] until then.
  CatchUpEntry? get ticked => _ticked;
  AllSeen? get allSeen => _allSeen;

  /// How many entries there are, for the number in the top bar.
  int get count => _open.length;

  /// How many came in since the page was opened.
  int get waiting {
    final shown = {for (final one in _onScreen) one.key: one.message.seq};
    return _open.where((one) {
      final seq = shown[one.key];
      return seq == null || one.message.seq > seq;
    }).length;
  }

  /// Whether anything on screen can be ticked off.
  bool get hasEntries => _onScreen.any((one) => one != _ticked);

  Iterable<CatchUpEntry> get _onScreen => _shown.expand((batch) => batch);

  Iterable<CatchUpEntry> get _open =>
      (_latest ?? const <CatchUpEntry>[]).where((one) => !_isSeen(one));

  bool _isSeen(CatchUpEntry entry) =>
      entry.message.seq <= (_changing[entry.key] ?? -1);

  /// Loads the list once somebody can see its number.
  void want() {
    if (_isWanted) return;
    _isWanted = true;
    unawaited(load());
  }

  /// Something may have changed on the server.
  void changed() {
    if (!_isWanted || _isDisposed) return;
    _soon ??= Timer(const Duration(seconds: 1), () {
      _soon = null;
      unawaited(load());
    });
  }

  /// A message is new, or has changed.
  void onMessage(Message message, {required bool isNew, required String me}) {
    if (!_isWanted) return;
    if (message.isDeleted) {
      final shown = _without((one) => one.message.id == message.id);
      if (shown != null) {
        _shown = shown;
        notifyListeners();
      }
    }
    final isListed = _all.any((one) => one.message.id == message.id);
    final mayBeListed =
        message.authorId != me &&
        (message.mentions(me) ||
            isNew && (message.threadRootId != null || message.poll != null));
    if (isListed || mayBeListed) changed();
  }

  /// The person read a channel, or the thread of the message with this id, on any device.
  void onRead(String id) {
    if (_all.any(
      (one) => id == (one.message.threadRootId ?? one.message.channelId),
    )) {
      changed();
    }
  }

  void onFollowed(String rootId, {required bool isFollowing}) {
    if (isFollowing || _all.any((one) => one.message.threadRootId == rootId)) {
      changed();
    }
  }

  Iterable<CatchUpEntry> get _all sync* {
    yield* _latest ?? const [];
    yield* _onScreen;
  }

  Future<void> _last = Future.value();

  /// One request after the other. An answer could otherwise be older than a tick that came
  /// back before it.
  Future<void> _inTurn(Future<void> Function() action) {
    final turn = _last.then((_) => _isDisposed ? null : action());
    _last = turn.then((_) {}, onError: (_) {});
    return turn;
  }

  bool _waitsToLoad = false;

  Future<void> load() async {
    if (_waitsToLoad) return;
    _waitsToLoad = true;
    await _inTurn(() async {
      _waitsToLoad = false;
      await _loadNow();
    });
  }

  Future<void> _loadNow() async {
    try {
      final first = await _api.catchUp();
      final found = [...first.entries];
      var hasMore = first.hasMore;
      for (var page = 1; page < _pages && hasMore; page++) {
        final next = await _api.catchUp(before: found.lastOrNull?.message.id);
        found.addAll(next.entries);
        hasMore = next.hasMore && next.entries.isNotEmpty;
      }
      if (_isDisposed) return;
      _problem = null;
      _latest = found;
      _latestMarks = first.servers;
      _hasMore = hasMore;
      _watchPolls();
      _compare();
    } on ApiException catch (error) {
      if (_isDisposed) return;
      // What was there before is still more useful than nothing.
      _problem = error;
    }
    notifyListeners();
  }

  /// The server says nothing when a poll ends.
  void _watchPolls() {
    _pollEnds?.cancel();
    final ends = [
      for (final one in _latest!)
        if (one.kind == CatchUpKind.poll) ?one.message.poll?.endsAt,
    ]..sort();
    if (ends.isEmpty) return;
    final left = ends.first.difference(DateTime.now());
    // This device's clock may be ahead of the server's.
    final wait = left.isNegative ? const Duration(minutes: 1) : left;
    _pollEnds = Timer(wait + const Duration(seconds: 1), changed);
  }

  /// Takes out of the page what is no longer on the list.
  void _compare() {
    final isIdle = _ticked == null && _allSeen == null;
    if (!_isOpen && offset == 0 || _isOpen && isIdle && !hasEntries) {
      return _take();
    }
    final latest = {for (final one in _latest!) one.key: one};
    final reach = _hasMore ? _latest!.lastOrNull?.message.createdAt : null;
    _shown = [
      for (final batch in _shown)
        [
          for (final one in batch)
            if (one == _ticked || _changing[one.key] == -1)
              one
            else if (latest[one.key] case final now?)
              // A newer reply waits with the others.
              now.message.seq > one.message.seq ? one : now
            else if (reach != null && one.message.createdAt.isBefore(reach))
              one,
        ],
    ];
  }

  void _take() {
    _keepTick();
    _allSeen = null;
    _marks = _latestMarks;
    _shown = [_open.toList()];
  }

  List<List<CatchUpEntry>>? _without(bool Function(CatchUpEntry) test) =>
      !_onScreen.any(test)
      ? null
      : [
          for (final batch in _shown) [...batch.where((one) => !test(one))],
        ];

  /// Shows what waited.
  void showNew() {
    offset = 0;
    _take();
    notifyListeners();
  }

  /// The page is on screen. Who left it further down comes back to the same place.
  void open() {
    _isOpen = true;
    if (_latest != null && (offset == 0 || !hasEntries)) _take();
    if (_problem != null) unawaited(load());
  }

  void close(double at) {
    _isOpen = false;
    offset = at;
    _keepTick();
    _allSeen = null;
  }

  /// Loads what is older than the last entry. Throws an [ApiException].
  Future<void> loadMore() => _inTurn(() async {
    if (!_hasMore) return;
    final page = await _api.catchUp(before: _latest?.lastOrNull?.message.id);
    if (_isDisposed) return;
    _pages++;
    final known = {for (final one in _onScreen) one.key};
    _latest = [..._latest!, ...page.entries];
    _hasMore = page.hasMore && page.entries.isNotEmpty;
    _shown = [
      ..._shown,
      [
        for (final one in page.entries)
          if (!known.contains(one.key) && !_isSeen(one)) one,
      ],
    ];
    notifyListeners();
  });

  /// Lets go of the entry that could be brought back.
  void _keepTick() {
    _tickedGoes?.cancel();
    final ticked = _ticked;
    if (ticked == null) return;
    _ticked = null;
    _shown = _without((one) => one == ticked) ?? _shown;
  }

  Future<void> _send(CatchUpEntry entry, {required bool isSeen}) {
    final message = entry.message;
    return switch (entry.kind) {
      CatchUpKind.mention => _api.seeMention(message.id, seen: isSeen),
      CatchUpKind.poll => _api.seePoll(message.id, seen: isSeen),
      CatchUpKind.reply || CatchUpKind.thread => _api.seeThread(
        message.threadRootId!,
        isSeen
            ? (seq: message.seq, insteadOf: null)
            : (seq: entry.seenSeq, insteadOf: message.seq),
      ),
    };
  }

  /// Ticks off [entry]. Throws an [ApiException], and the entry is back then.
  Future<void> tick(CatchUpEntry entry) async {
    _keepTick();
    _allSeen = null;
    _ticked = entry;
    _tickedGoes = Timer(undoTime, () {
      _keepTick();
      notifyListeners();
    });
    final seq = _changing[entry.key] = entry.message.seq;
    notifyListeners();
    try {
      await _inTurn(() => _send(entry, isSeen: true));
      _latest = [
        for (final one in _latest ?? const <CatchUpEntry>[])
          if (one.key != entry.key || one.message.seq > seq) one,
      ];
    } on ApiException {
      if (_ticked == entry) {
        _tickedGoes?.cancel();
        _ticked = null;
      }
      rethrow;
    } finally {
      _settle(entry.key, seq);
    }
  }

  /// Ticks off an entry whose message the person opened from here. Throws an [ApiException].
  Future<void> tickOpened(CatchUpEntry entry) async {
    await tick(entry);
    // They wanted that, so nothing has to offer a way back.
    if (_ticked == entry && !_isDisposed) {
      _keepTick();
      notifyListeners();
    }
  }

  /// Brings back the entry that was ticked off last. Throws an [ApiException].
  Future<void> untick() async {
    final entry = _ticked;
    if (entry == null) return;
    _tickedGoes?.cancel();
    _ticked = null;
    _changing[entry.key] = -1;
    notifyListeners();
    try {
      await _inTurn(() => _send(entry, isSeen: false));
      _putBack([entry]);
    } on ApiException {
      _shown = _without((one) => one == entry) ?? _shown;
      rethrow;
    } finally {
      _settle(entry.key, -1);
    }
  }

  void _putBack(Iterable<CatchUpEntry> entries) {
    final known = {for (final one in _latest!) one.key};
    _latest = [
      ..._latest!,
      for (final one in entries)
        if (!known.contains(one.key)) one,
    ]..sort((a, b) => b.message.createdAt.compareTo(a.message.createdAt));
  }

  /// The server has answered about [key], unless something newer is on its way.
  void _settle(String key, int seq) {
    if (_isDisposed) return;
    if (_changing[key] == seq) _changing.remove(key);
    notifyListeners();
    // Counts of threads, and entries beyond the last page, come from the server.
    changed();
  }

  Map<String, SeenTo> _sendMarks(
    Map<String, CatchUpMark> marks, {
    required bool isSeen,
  }) => {
    for (final MapEntry(key: id, value: mark) in marks.entries)
      if (mark.seq > mark.seenSeq)
        id: isSeen
            ? (seq: mark.seq, insteadOf: null)
            : (seq: mark.seenSeq, insteadOf: mark.seq),
  };

  /// Ticks off everything that was there when the page was opened, also what it has not
  /// loaded. Throws an [ApiException], and everything is back then.
  Future<void> seeAll() async {
    _keepTick();
    final before = (count: _onScreen.length, batches: _shown, marks: _marks);
    final seqs = {for (final one in _onScreen) one.key: one.message.seq};
    _allSeen = before;
    _shown = const [];
    _changing.addAll(seqs);
    notifyListeners();
    try {
      await _inTurn(
        () => _api.seeServers(_sendMarks(before.marks, isSeen: true)),
      );
      _latest = [
        for (final one in _latest!)
          if (one.message.seq > (seqs[one.key] ?? -1)) one,
      ];
    } on ApiException {
      if (_allSeen == before) {
        _allSeen = null;
        _shown = before.batches;
      }
      rethrow;
    } finally {
      for (final MapEntry(:key, :value) in seqs.entries) {
        _settle(key, value);
      }
    }
  }

  /// Takes back [seeAll]. Throws an [ApiException].
  Future<void> unseeAll() async {
    final before = _allSeen;
    if (before == null) return;
    _allSeen = null;
    _shown = before.batches;
    final keys = [for (final one in _onScreen) one.key];
    for (final key in keys) {
      _changing[key] = -1;
    }
    notifyListeners();
    try {
      await _inTurn(
        () => _api.seeServers(_sendMarks(before.marks, isSeen: false)),
      );
      _putBack(before.batches.expand((batch) => batch));
    } on ApiException {
      _allSeen = before;
      _shown = const [];
      rethrow;
    } finally {
      for (final key in keys) {
        _settle(key, -1);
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
    for (final timer in [_soon, _pollEnds, _tickedGoes]) {
      timer?.cancel();
    }
    super.dispose();
  }
}
