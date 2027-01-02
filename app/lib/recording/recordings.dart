import 'dart:async';

import 'package:flutter/widgets.dart';

import '../call/call_service.dart';
import '../call/recording_agreement.dart';
import '../state/session.dart';
import '../state/settings.dart';
import 'recording_files.dart';

/// Who records the call that this device is in, for the screens. It also plays the sound
/// that goes with a new sign, and then tells the one who records that this person has it.
///
/// Make one only together with the screens that show [names], because that is what it says.
class Recordings extends ChangeNotifier {
  Recordings(
    this._session,
    this._settings, {
    required this.files,
    required this._playSound,
    required this._isInFront,
  }) {
    _session.callState.addListener(_update);
    _update();
  }

  final Session _session;
  final Settings _settings;
  final RecordingFiles files;

  /// Completes when the sound that says "this is recorded" has ended, with whether it was
  /// really played.
  final Future<bool> Function()? _playSound;

  /// Whether the person can see the screens now, so not while the window is minimised or
  /// the phone is locked.
  final bool Function() _isInFront;

  /// The signs that came without a sound, and wait for the person to see them.
  final _unheard = <String>{};

  CallService get _calls => _session.calls;
  CallState get _state => _session.callState.value;

  static const _folderChoice = 'recording.folder';

  /// An app answers within a second, so it is only worth a message after this.
  static const patience = Duration(seconds: 4);

  bool _isDisposed = false;
  List<RecordingSign> _signs = const [];
  final _dismissed = <String>{};

  /// Those that were not recorded for longer than [patience], by the person in the call.
  final _late = <String>{};
  final _waiting = <String, Timer>{};
  final _dismissedLate = <String>{};
  FinishedRecording? _dismissedEnd;

  /// What a screen reader should say, because a sign that goes away says nothing.
  Stream<String> get stops => _stops.stream;
  final _stops = StreamController<String>.broadcast();

  OwnRecording? get own => _state.ownRecording;

  bool _isOwn(RecordingSign sign) =>
      _state.people.any((one) => one.isMe && one.id == sign.personId);

  String _nameOf(String userId) => userId == _session.account.id
      ? 'Your other device'
      : _session.nameInWords(userId, serverId: _session.callServerId);

  List<String> _namesOf(Iterable<RecordingSign> signs) => {
    for (final sign in signs)
      if (!_isOwn(sign)) _nameOf(sign.userId),
  }.toList();

  /// Everyone else who records.
  List<String> get names => _namesOf(_signs);

  /// Those whose start this person has not closed the message about.
  List<String> get news =>
      _namesOf(_signs.where((sign) => !_dismissed.contains(sign.id)));

  void dismissNews() {
    _dismissed.addAll(_signs.map((sign) => sign.id));
    notifyListeners();
  }

  /// Whether someone in the call records. Two devices of one person can differ, but the
  /// others see one person.
  bool isRecording(String userId) =>
      _signs.any((sign) => sign.userId == userId);

  bool get isRecorded => _signs.isNotEmpty;

  /// Whether the call panel has something to say.
  bool get isShown => own != null || names.isNotEmpty;

  /// Whether this device records, but without this person, because their app has not said
  /// that it shows the sign.
  bool isMissing(String personId) =>
      (own?.hasBegun ?? false) && own!.missing.contains(personId);

  /// The names of those who have been missing for a while.
  List<String> get missing => {
    for (final id in _late)
      if (!_dismissedLate.contains(id)) _nameOf(id.split(':').first),
  }.toList();

  void dismissMissing() {
    _dismissedLate.addAll(_late);
    notifyListeners();
  }

  /// How the last recording of this device ended, until the person closes the message.
  FinishedRecording? get finished =>
      identical(_state.lastRecording, _dismissedEnd)
      ? null
      : _state.lastRecording;

  void dismissFinished() {
    _dismissedEnd = _state.lastRecording;
    notifyListeners();
  }

  /// Where the next recording goes. Null while nobody chose one and there is no usual one.
  String? get folder =>
      _settings.choice<String>(_folderChoice) ?? files.usualFolder;

  bool get isUsualFolder => folder != null && folder == files.usualFolder;

  Future<void> changeFolder() async {
    final picked = await files.pickFolder();
    if (picked == null || _isDisposed) return;
    _settings.setChoice(
      _folderChoice,
      picked == files.usualFolder ? null : picked,
    );
    notifyListeners();
  }

  /// Throws a [CallException] if it can't.
  Future<void> start() async {
    final folder = this.folder;
    final String path;
    try {
      if (folder == null) throw const RecordingFolderException();
      path = await files.newFile(folder, DateTime.now());
    } on RecordingFolderException catch (error) {
      throw CallException(error.message);
    }
    await _calls.startRecording(path);
  }

  Future<void> stop() => _calls.stopRecording();

  Duration get length => _calls.recordingLength;

  void _update() {
    final state = _state;
    final before = {for (final sign in _signs) sign.id: sign};
    final gone = [
      for (final sign in _signs)
        if (!state.recordings.any((one) => one.id == sign.id)) sign,
    ];
    final isInCall = state.phase != CallPhase.idle;
    final stopped = _namesOf(gone);
    _signs = state.recordings;
    final ids = {for (final sign in _signs) sign.id};
    _dismissed.retainAll(ids);
    _unheard.retainAll(ids);
    _lookForMissing(state.ownRecording);
    notifyListeners();
    if (isInCall) {
      for (final name in stopped) {
        _stops.add('$name stopped recording');
      }
    }
    final fresh = {
      for (final sign in _signs)
        if (!before.containsKey(sign.id)) sign.id,
    };
    if (fresh.isNotEmpty) unawaited(_welcome(fresh));
  }

  /// The sign is on the screen by now, but the window can be minimised. Whoever records may
  /// have this person's voice once they have also heard it. Without a speaker, they have to
  /// have the sign in front of them instead.
  Future<void> _welcome(Set<String> fresh) async {
    var wasHeard = false;
    try {
      wasHeard = await _playSound?.call() ?? false;
    } on Object {
      // The same as no sound.
    }
    if (_isDisposed) return;
    if (wasHeard) {
      _confirm(fresh);
      return;
    }
    _unheard.addAll(_signs.map((sign) => sign.id).where(fresh.contains));
    await confirmSeen();
  }

  /// Call this when the person may have the screens in front of them again.
  Future<void> confirmSeen() async {
    if (_unheard.isEmpty || !_isInFront()) return;
    // What was not drawn yet is not seen.
    await WidgetsBinding.instance.endOfFrame;
    if (_isDisposed || !_isInFront()) return;
    _confirm(_unheard);
    _unheard.clear();
  }

  void _confirm(Set<String> ids) {
    for (final sign in _signs) {
      if (ids.contains(sign.id) && !_isOwn(sign)) {
        _calls.confirmRecording(sign.id);
      }
    }
  }

  void _lookForMissing(OwnRecording? own) {
    final missing = own != null && own.hasBegun
        ? own.missing
        : const <String>{};
    for (final id in [..._waiting.keys]) {
      if (!missing.contains(id)) _waiting.remove(id)!.cancel();
    }
    _late.retainAll(missing);
    _dismissedLate.retainAll(missing);
    for (final id in missing) {
      if (_late.contains(id)) continue;
      _waiting[id] ??= Timer(patience, () {
        _waiting.remove(id);
        _late.add(id);
        notifyListeners();
      });
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    _session.callState.removeListener(_update);
    for (final timer in _waiting.values) {
      timer.cancel();
    }
    unawaited(_stops.close());
    super.dispose();
  }
}
