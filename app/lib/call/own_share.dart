import 'call_encryption.dart';
import 'watch_agreement.dart';

/// Sends the picture of our own share, its sound or our voice: this app, or a program of its own.
abstract interface class ShareOutput {
  /// From now on, it goes out under the name of [keys], with these keys and no others.
  /// With null, nothing goes out.
  void use(SentKeys? keys);
}

/// Keeps the picture that we share, and its sound, on the keys of its watch group.
class OwnShare {
  /// [_onChanged] runs when [maySend] or [maySendSound] may have changed, and [onFailed]
  /// when the picture could not be encrypted. With [_isWithSound], [picture] sends the
  /// sound too, as far as the server lets it. With another [track], [picture] sends that
  /// instead, on a connection of its own.
  OwnShare({
    required this.keys,
    required this._encryption,
    required ShareOutput picture,
    required this._onChanged,
    required void Function() onFailed,
    this._isWithSound = false,
    WatchTrack track = WatchTrack.picture,
  }) {
    _picture = _Sent(picture, onFailed, track);
    update();
  }

  final SharedWatch keys;
  final CallEncryption _encryption;
  final void Function() _onChanged;
  final bool _isWithSound;
  late final _Sent _picture;
  _Sent? _sound;

  /// Whether a picture may leave this device now.
  bool get maySend => _maySend(_picture);

  /// Whether sound may.
  bool get maySendSound => switch (_sound) {
    final sound? => _maySend(sound),
    null => false,
  };

  bool _maySend(_Sent sent) =>
      keys.maySend &&
      !sent.needsNewKey &&
      sent.keys != null &&
      _encryption.maySend;

  /// Sends sound too, until [removeSound]. [onFailed] runs when it could not be encrypted.
  void addSound(ShareOutput sound, {required void Function() onFailed}) {
    removeSound();
    _sound = _Sent(sound, onFailed, WatchTrack.sound);
    update();
  }

  void removeSound() {
    final sound = _sound;
    if (sound == null) return;
    _sound = null;
    sound.group?.giveKeysTo(null, WatchTrack.sound);
    sound.output.use(null);
  }

  /// Call this whenever the keys have changed.
  void update() {
    for (final sent in [_picture, ?_sound]) {
      _update(sent);
    }
  }

  void _update(_Sent sent) {
    final group = keys.group;
    if (group != sent.group) {
      sent.group = group;
      sent.needsNewKey = true;
      final withSound = _isWithSound && sent == _picture;
      final made = sent.keys = group == null
          ? null
          : _encryption.sendWith(
              group.nameOf(sent.track),
              sound: withSound ? group.nameOf(WatchTrack.sound) : null,
              onChanged: () => _onUsing(sent, group),
              // The media library misses the keys of a group that is gone.
              onFailed: () {
                if (sent.group == group && _isInUse(sent)) sent.onFailed();
              },
            );
      sent.output.use(made);
      if (made != null) {
        made.keys.isLendingPaused = true;
        group!.giveKeysTo(made.keys, sent.track, withSound: withSound);
      }
    }
    if (!keys.maySend) sent.needsNewKey = true;
    _look(sent);
  }

  bool _isInUse(_Sent sent) => sent == _picture || sent == _sound;

  void _onUsing(_Sent sent, WatchGroup group) {
    if (sent.group != group || !_isInUse(sent)) return;
    _look(sent);
    _onChanged();
  }

  void _look(_Sent sent) {
    final epoch = sent.group?.epoch;
    final used = sent.keys;
    if (epoch == null || used == null) return;
    if (used.isUsing(epoch)) {
      if (keys.maySend) sent.needsNewKey = false;
      if (sent.track == WatchTrack.picture) keys.pictureUses(epoch);
    }
    used.keys.isLendingPaused = !_maySend(sent);
  }
}

class _Sent {
  _Sent(this.output, this.onFailed, this.track);

  final ShareOutput output;
  final void Function() onFailed;
  final WatchTrack track;
  WatchGroup? group;
  SentKeys? keys;

  /// Someone had to go, so the keys from before that must not be used again.
  bool needsNewKey = true;
}
