import 'dart:async';

import 'package:global_keys/global_keys.dart';

import 'voice_settings.dart';

/// Decides when the microphone is open during a call.
///
/// It starts closed, and closes whenever it is unsure. It knows nothing about
/// muting: a muted microphone stays muted whatever this decides.
class VoiceGate {
  VoiceGate({
    required this.setOpen,
    required this.level,
    required this.talkKeyWatcher,
    this.isForSoftVoice = _never,
  });

  /// Opens or closes the microphone in the call.
  final void Function(bool open) setOpen;

  /// How loud the microphone is, from 0 to 1.
  final Stream<double> level;

  /// Null where the system has no way to watch a key.
  final HoldWatcher? talkKeyWatcher;

  /// Whether the person talks softly. Then a quieter sound opens the microphone.
  final bool Function() isForSoftVoice;
  static bool _never() => false;

  /// The part of the chosen loudness that is enough for a soft voice: 12 dB less.
  static const softPart = 0.25;

  /// Keeps the ends of words, and short pauses in a sentence.
  static const voiceTail = Duration(milliseconds: 500);

  /// Keeps the last sound of a word for people who let go a little early.
  static const keyTail = Duration(milliseconds: 150);

  StreamSubscription<void>? _input;
  Timer? _tail;
  var _isOpen = false;
  var _isPushToTalk = false;
  var _isKeyHeld = false;
  var _isButtonHeld = false;

  /// Counts changes, so that an older one still in progress gives way.
  var _change = 0;

  /// Uses [settings] from now on. Returns what came of watching the talk key, or
  /// null when no key is needed or none was chosen. With [afterRelease], a talk key that is
  /// down already does not count until it is pressed again.
  Future<StartResult?> apply(
    VoiceSettings settings, {
    bool afterRelease = false,
  }) async {
    final stopped = stop();
    final change = _change;
    await stopped;
    if (change != _change) return null;
    switch (settings.mode) {
      case VoiceMode.voiceActivation:
        _input = level.listen(
          (level) {
            final part = isForSoftVoice() ? softPart : 1;
            if (level < settings.threshold * part) return;
            _open();
            _closeAfter(voiceTail);
          },
          onError: (_) => _close(),
          onDone: _close,
        );
        return null;
      case VoiceMode.pushToTalk:
        _isPushToTalk = true;
        final watcher = talkKeyWatcher;
        final key = settings.talkKey;
        if (watcher == null || key == null) return null;
        _input = watcher.changes.listen((held) {
          _isKeyHeld = held;
          _follow();
        });
        return watcher.start(key, afterRelease: afterRelease);
    }
  }

  /// Says whether the button on the screen is held. Counts only in push to talk.
  void hold(bool held) {
    if (!_isPushToTalk) return;
    _isButtonHeld = held;
    _follow();
  }

  /// Says that the button was taken away from the finger. Closes at once, because the
  /// system can stop the app before the time for the end of a word has passed.
  void letGo() {
    if (!_isPushToTalk) return;
    _isButtonHeld = false;
    if (!_isKeyHeld) _close();
  }

  /// Letting go of the key does not close what the button still holds open, and the
  /// other way round.
  void _follow() =>
      _isKeyHeld || _isButtonHeld ? _open() : _closeAfter(keyTail);

  /// Closes the microphone and stops watching.
  Future<void> stop() async {
    _change++;
    // Nothing arrives after this call, so there is no need to wait for it.
    unawaited(_input?.cancel());
    _input = null;
    // Whatever is held now has to be let go and pressed again.
    _isPushToTalk = _isKeyHeld = _isButtonHeld = false;
    _close();
    await talkKeyWatcher?.stop();
  }

  /// Whether it holds the microphone open now.
  bool get isOpen => _isOpen;

  /// Whether the person holds a key or button to talk, or just let go of it.
  bool get isHeldOpen => _isPushToTalk && _isOpen;

  void _open() {
    _tail?.cancel();
    _tail = null;
    _set(true);
  }

  void _closeAfter(Duration tail) {
    _tail?.cancel();
    _tail = Timer(tail, _close);
  }

  void _close() {
    _tail?.cancel();
    _tail = null;
    _set(false);
  }

  void _set(bool open) {
    if (open == _isOpen) return;
    _isOpen = open;
    setOpen(open);
  }
}
