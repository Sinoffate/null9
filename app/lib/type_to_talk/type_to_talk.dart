import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:speech/speech.dart';

import '../call/call_service.dart';
import '../sounds/join_sounds.dart' show tamed;
import '../sounds/sound_player.dart';
import '../state/settings.dart';

/// Why a line was not read.
enum TalkProblem {
  /// The voice made no sound of it, as with letters of another alphabet.
  unreadable,
  failed,
}

/// A line that someone typed. Two of them can have the same text.
class TypedLine {
  TypedLine(this.text);

  final String text;
  final _over = Completer<void>();

  bool get _isOver => _over.isCompleted;

  void _end() {
    if (!_isOver) _over.complete();
  }

  /// Waits for [time], or less if it ends.
  Future<void> _wait(Duration time) =>
      _over.future.timeout(time, onTimeout: () {});
}

/// Reads lines that the person types out to the others in the call, one after the other.
///
/// The voice is made on this device, and only its sound goes into the call. The lines are
/// in memory until they were read, and never in a file, a log or an error.
class TypeToTalk extends ChangeNotifier {
  TypeToTalk({
    required this._calls,
    required this._settings,
    required this._maker,
    required this._player,
    required this._speakerId,
    bool Function()? isSoundNext,
  }) : _isSoundNext = isSoundNext ?? (() => false) {
    _calls.state.addListener(_onCall);
  }

  /// The most characters in a line, about 25 seconds.
  static const longestLine = 300;

  /// The most lines that wait for the one that is read.
  static const mostWaiting = 5;

  /// How often to look whether something has ended.
  static const _look = Duration(milliseconds: 100);

  /// Making the sound of a line takes about a second at most.
  static const _longestWork = Duration(seconds: 15);

  /// How long to say that a moderator stopped a line.
  static const _stoppedFor = Duration(seconds: 10);

  static const _voice = 'type_to_talk.voice';

  final CallService _calls;
  final Settings _settings;
  final SpeechMaker _maker;

  /// Lets the person hear their own lines. Null where Null9 can't.
  final SoundPlayer? _player;

  /// The speaker that the person chose for calls.
  final String? Function() _speakerId;

  /// Whether a sound from the soundboard plays, or comes before the next line.
  final bool Function() _isSoundNext;

  final _waiting = <TypedLine>[];
  final _unread = <(TypedLine, TalkProblem)>[];
  TypedLine? _line;
  bool _isHeld = false;
  bool _isRunning = false;
  bool _isDisposed = false;
  Timer? _stopped;

  /// The line that is read, or is about to be.
  TypedLine? get reading => _line;

  /// Whether [reading] can't begin before a sound from the soundboard has ended.
  bool get isHeld => _line != null && _isHeld;

  /// The lines that come after it.
  List<TypedLine> get waiting => List.unmodifiable(_waiting);
  bool get isFull => _waiting.length >= mostWaiting;

  /// The lines that did not work while the person was typing another one.
  List<(TypedLine, TalkProblem)> get unread => List.unmodifiable(_unread);

  /// Why what is in [draft] was not read. Null if it never was a line.
  TalkProblem? get problem => _problem;
  TalkProblem? _problem;

  /// What the person is typing. It stays until the call ends, and a line that did not work
  /// comes back here.
  String get draft => _draft;
  String _draft = '';
  set draft(String text) {
    if (text == _draft) return;
    _draft = text;
    _problem = null;
    notifyListeners();
  }

  /// How many characters of [draft] count.
  int get length => _draft.trim().characters.length;

  /// Whether a moderator has just stopped a line.
  bool get wasStopped => _stopped != null;

  /// The voices to choose from. Null until [findVoices] has asked, and empty without any.
  List<SpeechVoice>? get voices => _voices;
  List<SpeechVoice>? _voices;

  /// The voice that the person chose for this. Null for the system's own choice.
  String? get voiceId => _settings.choice<String>(_voice);
  set voiceId(String? id) {
    _settings.setChoice(_voice, id);
    notifyListeners();
  }

  /// Asks the system again, because the person can add voices to it.
  Future<void> findVoices() async {
    try {
      _voices = await _maker.voices();
    } on Object catch (error) {
      // Without an answer, a line may work all the same.
      if (error == SpeechProblem.noVoice) _voices = const [];
    }
    _tell();
  }

  /// Whether a line can go into the call. This doesn't depend on the microphone, so it is
  /// also true for someone who muted themselves.
  bool get isPossible =>
      _calls.canPlaySounds &&
      _calls.state.value.phase == CallPhase.inCall &&
      _calls.state.value.maySpeak;

  /// Whether [draft] can be read out as it is.
  bool get canSay =>
      isPossible && !isFull && length > 0 && length <= longestLine;

  /// Reads [draft] out after the lines before it, and empties it.
  void say() {
    if (!canSay) return;
    final line = TypedLine(_draft.trim());
    _draft = '';
    _problem = null;
    _add(line);
  }

  /// Tries one of the [unread] lines again.
  void tryAgain(TypedLine line) {
    if (!isPossible || isFull) return;
    if (_forget(line)) _add(TypedLine(line.text));
  }

  void _add(TypedLine line) {
    _waiting.add(line);
    notifyListeners();
    if (!_isRunning) unawaited(_run());
  }

  /// Takes a line back, wherever it is. The next one goes on.
  void remove(TypedLine line) {
    if (line == _line) return skip();
    if (_waiting.remove(line) || _forget(line)) _tell();
  }

  bool _forget(TypedLine line) {
    final count = _unread.length;
    _unread.removeWhere((one) => one.$1 == line);
    return _unread.length < count;
  }

  /// Ends the line that is read, and goes on with the next one.
  void skip() {
    final line = _line;
    if (line == null) return;
    line._end();
    // At once, also while the call is still getting ready for it.
    unawaited(_silence());
  }

  /// Ends the line that is read, and forgets the others.
  void stop() {
    if (_waiting.isEmpty && _line == null) return;
    _waiting.clear();
    skip();
    _tell();
  }

  void _onCall() {
    final state = _calls.state.value;
    // Also when this person goes to another channel, where other people would hear it.
    final isInCall =
        state.phase == CallPhase.inCall ||
        state.phase == CallPhase.reconnecting;
    if (!isInCall) {
      stop();
      _sayStopped(false);
      if (_draft.isEmpty && _unread.isEmpty) return;
      _draft = '';
      _problem = null;
      _unread.clear();
      _tell();
    } else if (!state.maySpeak) {
      if (_line != null) _sayStopped(true);
      stop();
    } else if (wasStopped) {
      _sayStopped(false);
      _tell();
    }
  }

  void _sayStopped(bool isStopped) {
    _stopped?.cancel();
    _stopped = !isStopped
        ? null
        : Timer(_stoppedFor, () {
            _stopped = null;
            _tell();
          });
  }

  Future<void> _run() async {
    _isRunning = true;
    while (_waiting.isNotEmpty) {
      final line = _line = _waiting.removeAt(0);
      _tell();
      TalkProblem? problem;
      try {
        problem = await _read(line);
      } on Object {
        // Whatever it is, such as the person's own speaker, the next line must still go on.
        // The error could quote the line, so it goes nowhere.
        await _silence();
        problem = TalkProblem.failed;
      }
      _line = null;
      _isHeld = false;
      if (problem != null && !line._isOver) _giveBack(line, problem);
      _tell();
    }
    _isRunning = false;
  }

  void _giveBack(TypedLine line, TalkProblem problem) {
    if (_draft.trim().isNotEmpty) return _unread.add((line, problem));
    _draft = line.text;
    _problem = problem;
  }

  /// Answers why it did not work, if it did not.
  Future<TalkProblem?> _read(TypedLine line) async {
    final Int16List sound;
    try {
      sound = tamed(
        await _maker.speak(line.text, voiceId: voiceId).timeout(_longestWork),
      );
    } on Object catch (error) {
      // The error could quote the line, so it goes nowhere.
      if (error == SpeechProblem.noVoice) {
        _voices = const [];
        _waiting.clear();
      }
      return TalkProblem.failed;
    }
    if (sound.isEmpty) return TalkProblem.unreadable;
    // A sound from the soundboard ends first.
    while (!line._isOver &&
        (_isSoundNext() ||
            _calls.sentSound != null ||
            _calls.state.value.phase != CallPhase.inCall)) {
      if (!_isHeld && _isSoundNext()) {
        _isHeld = true;
        _tell();
      }
      await line._wait(_look);
    }
    if (line._isOver) return null;
    if (_isHeld) {
      _isHeld = false;
      _tell();
    }
    await _calls.playSound(sound, use: SentSound.line);
    if (line._isOver) {
      await _silence();
      return null;
    }
    if (!_isSent) return null;
    final heard = _calls.state.value.isDeafened
        ? null
        : _player?.start(
            sound,
            name: 'Typed messages',
            speakerId: _speakerId(),
          );
    while (!line._isOver && _isSent) {
      await line._wait(_look);
    }
    if (line._isOver) {
      await _silence();
      // Without this, the person hears the last bit a moment later than it is sent.
      heard?.stop();
    }
    return null;
  }

  bool get _isSent => _calls.sentSound == SentSound.line;

  Future<void> _silence() async {
    if (_isSent) await _calls.stopSound();
  }

  void _tell() {
    if (!_isDisposed) notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _calls.state.removeListener(_onCall);
    _stopped?.cancel();
    stop();
    super.dispose();
  }
}
