import 'call_encryption.dart';
import 'watch_agreement.dart';

/// Sends the picture of our own share: this app, or a program of its own.
abstract interface class SharePicture {
  /// From now on, the picture goes out under the name of [keys], with these keys and no
  /// others. With null, nothing goes out.
  void use(SentKeys? keys);
}

/// Keeps the picture that we share on the keys of its watch group.
class OwnShare {
  /// [_onChanged] runs when [maySend] may have changed, and [_onFailed] when something
  /// could not be encrypted.
  OwnShare({
    required this.keys,
    required this._encryption,
    required this._picture,
    required this._onChanged,
    required this._onFailed,
  }) {
    update();
  }

  final SharedWatch keys;
  final CallEncryption _encryption;
  final SharePicture _picture;
  final void Function() _onChanged;
  final void Function() _onFailed;

  WatchGroup? _group;
  SentKeys? _sent;

  /// Someone had to go, so the keys from before that must not be used again.
  bool _needsNewKey = true;

  /// Whether a picture may leave this device now.
  bool get maySend =>
      keys.maySend && !_needsNewKey && _sent != null && _encryption.hasKeys;

  /// Call this whenever the keys have changed.
  void update() {
    final group = keys.group;
    if (group != _group) {
      _group = group;
      _needsNewKey = true;
      final sent = _sent = group == null
          ? null
          : _encryption.sendWith(
              group.keyName,
              onChanged: () => _onUsing(group),
              // The media library misses the keys of a group that is gone.
              onFailed: () {
                if (_group == group) _onFailed();
              },
            );
      _picture.use(sent);
      if (sent != null) {
        sent.keys.isLendingPaused = true;
        group!.giveKeysTo(sent.keys);
      }
    }
    if (!keys.maySend) _needsNewKey = true;
    _look();
  }

  void _onUsing(WatchGroup group) {
    if (_group != group) return;
    _look();
    _onChanged();
  }

  void _look() {
    final epoch = _group?.epoch;
    final sent = _sent;
    if (epoch == null || sent == null) return;
    if (sent.isUsing(epoch)) {
      if (keys.maySend) _needsNewKey = false;
      keys.pictureUses(epoch);
    }
    sent.keys.isLendingPaused = !maySend;
  }
}
