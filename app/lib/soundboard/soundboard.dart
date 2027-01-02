import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:soundboard/soundboard.dart';

import '../call/call_service.dart';
import '../sounds/sound_player.dart';
import '../state/settings.dart';
import 'board_sound.dart';
import 'sound_files.dart';

/// Someone's own sounds, and which of them plays.
class Soundboard extends ChangeNotifier {
  Soundboard({
    required this._calls,
    required this._settings,
    required this._player,
    required this._speakerId,
    this._files = const SystemSoundFiles(),
  }) {
    _sounds = loadSounds(_settings);
    _calls.state.addListener(_onCall);
  }

  /// A file is read into memory, so it can't be of any size. 15 seconds fit in every way
  /// that people usually save them.
  static const largestFile = 5 * 1024 * 1024;
  static const longestName = 40;

  final CallService _calls;
  final Settings _settings;

  /// Lets the person hear their own sounds. Null where Null9 can't.
  final SoundPlayer? _player;

  /// The speaker that the person chose for calls.
  final String? Function() _speakerId;
  final SoundFiles _files;

  late List<BoardSound> _sounds;
  List<BoardSound> get sounds => _sounds;

  /// The sound that plays into the call, or is about to.
  BoardSound? get playing => _playing;
  BoardSound? _playing;

  /// How much of [playing] the others have got.
  Duration get position => _calls.soundPosition ?? Duration.zero;

  /// Whether [playing] can't begin before the typed line that is read now has ended.
  bool get isHeld => _isHeld;
  bool _isHeld = false;

  /// The sound that plays to this person alone.
  BoardSound? get trying => _trying;
  BoardSound? _trying;

  SoundPlayback? _heard;
  Timer? _looks;

  /// Counts presses, so that an older one still in progress gives way.
  int _press = 0;
  bool _isDisposed = false;

  BoardSound? find(String id) =>
      _sounds.where((sound) => sound.id == id).firstOrNull;

  // Changing them

  /// Asks for a file and adds it. Answers why that did not work, if it did not.
  Future<String?> add() async {
    final PickedSound? file;
    try {
      file = await _files.pick();
    } on Exception {
      return 'The file could not be opened.';
    }
    if (file == null) return null;
    final problem = await _add(file);
    return problem == null ? null : '${file.name} was not added. $problem';
  }

  Future<String?> _add(PickedSound file) async {
    if (file.size > largestFile) {
      return 'It has ${_megabytes(file.size)} MB, and a sound file can have '
          '${_megabytes(largestFile)} MB.';
    }
    try {
      final sound = await _files.decode(await file.read());
      final id = _newId();
      await _files.save(id, sound);
      if (_isDisposed) return null;
      _change([
        ..._sounds,
        BoardSound(
          id: id,
          name: _nameOf(file.name),
          fileName: file.name,
          length: lengthOf(sound),
        ),
      ]);
      return null;
    } on SoundException catch (error) {
      return switch (error.problem) {
        SoundProblem.unreadable =>
          'It is damaged, or it is not a WAV, OGG Vorbis or MP3 file.',
        SoundProblem.tooLong => switch (error.length) {
          final length? =>
            'It is ${lengthInWords(length)} long, and a sound can last '
                '$longestSound seconds.',
          null => 'It is too long. A sound can last $longestSound seconds.',
        },
        SoundProblem.silent => 'There is nothing to hear in it.',
      };
    } on FileSystemException {
      return 'It could not be read, or there is no room left on this device.';
    }
  }

  static int _megabytes(int bytes) => (bytes / (1024 * 1024)).ceil();

  static String _newId() {
    final random = Random.secure();
    return [
      for (var i = 0; i < 8; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
  }

  static String _nameOf(String fileName) {
    final end = fileName.lastIndexOf('.');
    final name = (end > 0 ? fileName.substring(0, end) : fileName).trim();
    return name.characters.take(longestName).toString();
  }

  void rename(BoardSound sound, String name) =>
      _replace(sound.id, (old) => old.having(name: name));

  /// Also counts for a sound that plays now, from the next time on.
  void setVolume(BoardSound sound, double volume) =>
      _replace(sound.id, (old) => old.having(volume: volume));

  void _replace(String id, BoardSound Function(BoardSound old) change) =>
      _change([
        for (final sound in _sounds) sound.id == id ? change(sound) : sound,
      ]);

  Future<void> remove(BoardSound sound) async {
    if (_playing?.id == sound.id || _trying?.id == sound.id) await stop();
    _change([
      for (final other in _sounds)
        if (other.id != sound.id) other,
    ]);
    await _files.delete(sound.id);
  }

  void _change(List<BoardSound> sounds) {
    _sounds = List.unmodifiable(sounds);
    saveSounds(_settings, _sounds);
    notifyListeners();
  }

  // Playing them

  /// Plays a sound into the call, or stops it if it plays already. Any other one stops.
  /// A typed line that is read now ends first. Throws a [CallException] if it can't.
  Future<void> press(BoardSound sound) async {
    final isOn = _playing?.id == sound.id;
    await stop();
    if (isOn) return;
    final press = _press;
    _playing = sound;
    notifyListeners();
    try {
      final samples = await _load(sound);
      if (press != _press || !await _afterLine(press)) return;
      await _calls.playSound(samples, volume: sound.volume);
      if (press != _press) return;
      if (!_isSent) return _end();
      if (!_calls.state.value.isDeafened) _play(samples, sound.volume);
      _looks = Timer.periodic(
        const Duration(milliseconds: 200),
        (_) => _look(),
      );
      notifyListeners();
    } on CallException {
      if (press == _press) _end();
      rethrow;
    }
  }

  /// Waits until no typed line is read. Answers whether the sound may still begin.
  Future<bool> _afterLine(int press) async {
    if (_calls.sentSound != SentSound.line) return true;
    _isHeld = true;
    notifyListeners();
    while (_calls.sentSound == SentSound.line) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (press != _press) return false;
    }
    _isHeld = false;
    final state = _calls.state.value;
    if (state.phase == CallPhase.inCall && state.maySpeak) return true;
    _end();
    return false;
  }

  /// Plays a sound to this person alone, or stops that.
  Future<void> tryOut(BoardSound sound) async {
    final isOn = _trying?.id == sound.id;
    await stop();
    if (isOn) return;
    final press = _press;
    _trying = sound;
    notifyListeners();
    try {
      final samples = await _load(sound);
      if (press != _press) return;
      await _play(samples, sound.volume)?.done;
    } finally {
      if (press == _press) _end();
    }
  }

  Future<Int16List> _load(BoardSound sound) async =>
      await _files.load(sound.id) ??
      (throw CallException(
        'The file of ${sound.name} is gone. Remove the sound and add it again.',
      ));

  SoundPlayback? _play(Int16List samples, double volume) =>
      _heard = _player?.start(
        volume == 1
            ? samples
            : Int16List.fromList([
                for (final sample in samples) (sample * volume).round(),
              ]),
        name: 'Soundboard',
        speakerId: _speakerId(),
      );

  Future<void> stop() async {
    final wasPlaying = _playing != null;
    _end();
    if (wasPlaying && _isSent) await _calls.stopSound();
  }

  void _end() {
    _press++;
    _isHeld = false;
    _looks?.cancel();
    _looks = null;
    _heard?.stop();
    _heard = null;
    if (_playing == null && _trying == null) return;
    _playing = _trying = null;
    if (!_isDisposed) notifyListeners();
  }

  /// A typed line may have taken its place.
  bool get _isSent => _calls.sentSound == SentSound.board;

  void _look() {
    if (_isSent) return notifyListeners();
    // The person hears the last bit of it a moment later than it is sent.
    _heard = null;
    _end();
  }

  void _onCall() {
    final state = _calls.state.value;
    // A moderator or the server may have stopped it, or the call has ended.
    if (_looks != null && !_isSent) {
      if (state.phase != CallPhase.inCall || !state.maySpeak) _end();
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    unawaited(stop());
    _calls.state.removeListener(_onCall);
    super.dispose();
  }
}

/// Such as `3 seconds` or `2 minutes`.
String lengthInWords(Duration length) {
  String some(int count, String unit) => '$count $unit${count == 1 ? '' : 's'}';
  final seconds = max(1, (length.inMilliseconds / 1000).round());
  return seconds < 100
      ? some(seconds, 'second')
      : some((seconds / 60).round(), 'minute');
}
