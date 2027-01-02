import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../direct/direct_parts.dart';
import '../state/session.dart';
import '../tasks/task_news.dart' show ToldTasks;

/// Tells the person about the stickers that others made from their pictures. Each stays until
/// they answer, on whichever device.
class StickerNews extends ChangeNotifier {
  StickerNews(
    this._session, {
    required this._told,
    required this._isHeldBack,
    required this._mayNotify,
    required this._notify,
    required this._clear,
  }) {
    _listening = _session.stickerNews.listen((_) => unawaited(look()));
    _session.liveStatus.addListener(_onStatus);
    _session.addListener(_tell);
    _onStatus();
  }

  final Session _session;

  /// Those that this device had a notification about.
  final ToldTasks _told;

  /// Whether nothing that others wrote may show now.
  final bool Function() _isHeldBack;
  final Future<bool> Function() _mayNotify;
  final void Function(StickerFromYours sticker) _notify;
  final void Function(String stickerId) _clear;

  late final StreamSubscription<void> _listening;
  List<StickerFromYours> _all = const [];
  final Set<String> _notified = {};
  bool _isConnected = false;
  bool _isLooking = false;
  bool _looksAgain = false;
  bool _isDisposed = false;

  /// What to show in the app, the newest last.
  List<StickerFromYours> get cards => _isHeldBack()
      ? const []
      : [
          for (final sticker in _all)
            if (!_session.hasBlocked(sticker.byId) &&
                serverNameOf(sticker) != null &&
                // Someone may have taken it out since.
                (_session.stickers
                        .known(sticker.serverId)
                        ?.byId
                        .containsKey(sticker.id) ??
                    true))
              sticker,
        ];

  /// Null while the server is not loaded.
  String? serverNameOf(StickerFromYours sticker) => _session.servers
      .where((server) => server.id == sticker.serverId)
      .firstOrNull
      ?.name;

  void _onStatus() {
    final was = _isConnected;
    _isConnected = _session.liveStatus.value.isConnected;
    if (_isConnected && !was) unawaited(look());
  }

  Future<void> look() async {
    if (!_session.triesLater || _isDisposed) return;
    if (_isLooking) {
      _looksAgain = true;
      return;
    }
    _isLooking = true;
    do {
      _looksAgain = false;
      try {
        final found = await _session.api.stickersFromYours();
        if (_isDisposed) return;
        final ids = {for (final sticker in found) sticker.id};
        for (final id in _notified.difference(ids)) {
          _clear(id);
        }
        _notified.retainAll(ids);
        _all = found;
        _tell();
      } on ApiException {
        // An older server has none, and the next connection looks again.
      }
    } while (_looksAgain);
    _isLooking = false;
  }

  void _tell() {
    if (_all.isEmpty && !hasListeners) return;
    for (final sticker in cards) {
      if (!_notified.add(sticker.id) || _told.contains(sticker.id)) continue;
      unawaited(_tellOf(sticker));
    }
    notifyListeners();
  }

  Future<void> _tellOf(StickerFromYours sticker) async {
    final may = await _mayNotify();
    if (_isDisposed || !may || !cards.contains(sticker)) return;
    _told.add(sticker.id);
    _notify(sticker);
  }

  /// To call when streamer mode may have changed.
  void refresh() => _tell();

  /// The person doesn't mind the sticker. Throws an [ApiException].
  Future<void> fine(StickerFromYours sticker) async {
    await _session.api.sawStickers([sticker.id]);
    _drop(sticker);
  }

  /// Takes it out for everyone. Throws an [ApiException].
  Future<void> takeBack(StickerFromYours sticker) async {
    final StickerFromYours(:serverId, :id) = sticker;
    try {
      await _session.stickers.change(
        serverId,
        (api) => api.removeSticker(serverId, id),
      );
    } on ApiException catch (error) {
      // It is out already.
      if (error.problem != ApiProblem.notFound &&
          error.problem != ApiProblem.gone) {
        rethrow;
      }
    }
    _drop(sticker);
  }

  void _drop(StickerFromYours sticker) {
    if (_isDisposed) return;
    _all = [
      for (final other in _all)
        if (other.id != sticker.id) other,
    ];
    _clear(sticker.id);
    notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    unawaited(_listening.cancel());
    _session.liveStatus.removeListener(_onStatus);
    _session.removeListener(_tell);
    super.dispose();
  }
}
