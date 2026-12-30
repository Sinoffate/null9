import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:voice_messages/voice_messages.dart';

import '../call/call_service.dart';
import '../call/loudness.dart';
import '../files/outgoing_file.dart';
import '../voice_input/voice_input.dart';
import 'voice_file.dart';

enum DraftPhase { opening, recording, finishing, ready, failed }

/// Why a recording ended without the person asking for it.
enum DraftEnd { longest, largest, call }

/// A voice message from the first word until it is sent or thrown away. It is only in
/// memory all that time.
class VoiceDraft extends ChangeNotifier {
  VoiceDraft(this._voice, {required this.maxBytes});

  final VoiceInput _voice;

  /// The largest file that the server takes.
  final int maxBytes;

  /// The end of a recording takes a little more room than was counted. This is far more.
  static const _spareBytes = 20000;

  VoiceRecording? _recording;
  bool _isMine = false;
  bool _isStopped = false;
  final _over = Completer<void>();
  bool _isDisposed = false;

  DraftPhase get phase => _phase;
  DraftPhase _phase = DraftPhase.opening;

  /// What to tell the person after [DraftPhase.failed].
  String? get problem => _problem;
  String? _problem;

  DraftEnd? get end => _end;
  DraftEnd? _end;

  /// How long it is so far.
  Duration get length => _length;
  Duration _length = Duration.zero;

  /// How loud the last seconds were, each number from 0 to 1 for a tenth of a second. The
  /// newest is last.
  ValueListenable<List<double>> get levels => _levels;
  final _levels = ValueNotifier(const <double>[]);
  static const _mostLevels = 60;
  double _loudest = 0;
  int _levelAt = 0;

  /// To listen to it, once it is [DraftPhase.ready].
  VoiceMessage? get message => _message;
  VoiceMessage? _message;

  /// To send it, once it is [DraftPhase.ready].
  OutgoingFile? get file => _file;
  OutgoingFile? _file;

  Future<void> start() async {
    try {
      _recording = VoiceRecording();
      _isMine = true;
      await _voice.record(
        onSound: _add,
        onEnded: _finish,
        isCancelled: () => _isStopped,
      );
      if (_isDisposed || _phase != DraftPhase.opening) return;
      if (_isStopped) return _fail('Nothing was recorded.');
      _show(DraftPhase.recording);
    } on CallException catch (error) {
      _fail(error.message);
    } on VoiceException {
      _fail('Null9 could not record here.');
    }
  }

  /// Ends the recording and keeps it.
  void stop() {
    _isStopped = true;
    if (_isMine) unawaited(_voice.recorder.stop());
  }

  /// Ends the recording, if it still goes on, and gives the file. Null if there is none.
  Future<OutgoingFile?> finish() async {
    if (_phase == DraftPhase.opening || _phase == DraftPhase.recording) stop();
    await _over.future;
    return _file;
  }

  void _add(Uint8List sound) {
    final recording = _recording;
    if (recording == null) return;
    try {
      recording.add(sound);
    } on VoiceException {
      _fail('Null9 could not go on recording.');
      stop();
      return;
    }
    _loudest = max(_loudest, loudness(sound));
    if (recording.samples - _levelAt >= voiceRate ~/ 10) {
      final old = _levels.value;
      _levels.value = [...old.skip(old.length < _mostLevels ? 0 : 1), _loudest];
      _loudest = 0;
      _levelAt = recording.samples;
    }
    final length = voiceLength(recording.samples);
    // The screen shows whole seconds.
    final isNew = length.inSeconds != _length.inSeconds;
    _length = length;
    if (length >= longestVoiceMessage) {
      _end = DraftEnd.longest;
      stop();
    } else if (recording.size + _spareBytes >= maxBytes) {
      _end = DraftEnd.largest;
      stop();
    } else if (isNew) {
      notifyListeners();
    }
  }

  Future<void> _finish() async {
    _isMine = false;
    final recording = _recording;
    _recording = null;
    if (recording == null) return;
    if (!_voice.canRecord) _end = DraftEnd.call;
    _show(DraftPhase.finishing);
    final bytes = recording.finish();
    final message = bytes == null ? null : await VoiceMessage.read(bytes);
    if (_isDisposed) return;
    if (bytes == null || message == null) {
      return _fail(
        _end == DraftEnd.call
            ? 'A call is using the microphone.'
            : 'Nothing was recorded.',
      );
    }
    _message = message;
    _length = message.length;
    _file = voiceFile(bytes, message.length);
    _show(DraftPhase.ready);
  }

  void _fail(String problem) {
    _isMine = false;
    _recording?.cancel();
    _recording = null;
    if (_isDisposed) return;
    _problem = problem;
    _show(DraftPhase.failed);
  }

  void _show(DraftPhase phase) {
    if (_isDisposed) return;
    _phase = phase;
    if (phase == DraftPhase.ready || phase == DraftPhase.failed) {
      _over.complete();
    }
    notifyListeners();
  }

  /// Throws away what was not sent.
  @override
  void dispose() {
    _isDisposed = true;
    _recording?.cancel();
    _recording = null;
    stop();
    _file = null;
    if (!_over.isCompleted) _over.complete();
    _levels.dispose();
    super.dispose();
  }
}
