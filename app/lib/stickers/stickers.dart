import 'dart:async';
import 'dart:typed_data';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../profiles/profile_pictures.dart';

/// The stickers of the servers that this person is on, and their pictures.
class Stickers {
  Stickers(this._api, {required this._isWanted, required this._onChange});

  final Null9Api _api;

  /// Whether a server is still one of this person's.
  final bool Function(String serverId) _isWanted;
  final void Function() _onChange;

  /// Each picture that proved to be safe to open.
  late final pictures = ProfilePictures.stickers(_api);

  static const _pause = Duration(seconds: 10);

  /// Null for a server that is too old to have any.
  final Map<String, StickerList?> _lists = {};
  final Set<String> _loading = {};
  final Set<String> _loadAgain = {};
  final Map<String, Timer> _loadLater = {};
  bool _isDisposed = false;

  /// Those of one server. Null while they load, or if it can't have any. Asks for them once
  /// someone needs them.
  StickerList? of(String serverId) {
    if (!_lists.containsKey(serverId) &&
        !_loadLater.containsKey(serverId) &&
        !_loading.contains(serverId) &&
        _isWanted(serverId)) {
      unawaited(load(serverId));
    }
    return _lists[serverId];
  }

  /// The same without asking for them.
  StickerList? known(String serverId) => _lists[serverId];

  Future<void> load(String serverId) async {
    _loadLater.remove(serverId)?.cancel();
    if (!_loading.add(serverId)) {
      _loadAgain.add(serverId);
      return;
    }
    do {
      _loadAgain.remove(serverId);
      try {
        final found = await _api.serverStickers(serverId);
        if (_isDisposed || !_isWanted(serverId)) break;
        _lists[serverId] = found;
        _onChange();
      } on ApiException {
        if (_isDisposed || !_isWanted(serverId)) break;
        if (_loadAgain.contains(serverId)) continue;
        _loadLater[serverId] = Timer(_pause, () => unawaited(load(serverId)));
      }
    } while (_loadAgain.contains(serverId));
    _loading.remove(serverId);
  }

  /// Loads those of a server again if they were needed before.
  void changed(String serverId) {
    if (_lists.containsKey(serverId) || _loading.contains(serverId)) {
      unawaited(load(serverId));
    }
  }

  void forget(String serverId) {
    _loadLater.remove(serverId)?.cancel();
    _lists.remove(serverId);
  }

  /// Changes something, and has the lists as they are after that. Throws an [ApiException].
  Future<void> change(
    String serverId,
    Future<void> Function(Null9Api api) what,
  ) async {
    await what(_api);
    if (!_isDisposed) await load(serverId);
  }

  static const _inGroup = 12;

  /// The content of [one] for a private message. What is not here yet comes together with its
  /// neighbours in the list, so that the server can't tell which of them it is for.
  Future<Uint8List> forPrivate(StickerList list, ServerSticker one) async {
    final from = list.all.indexOf(one) ~/ _inGroup * _inGroup;
    final group = {
      for (final other in list.all.skip(from).take(_inGroup))
        other.id: pictures.load(other.id),
    };
    for (final MapEntry(:key, :value) in group.entries) {
      // Nobody waits for the others.
      if (key != one.id) value.ignore();
    }
    return group[one.id] ?? pictures.load(one.id);
  }

  void dispose() {
    _isDisposed = true;
    for (final timer in _loadLater.values) {
      timer.cancel();
    }
    pictures.dispose();
  }
}
