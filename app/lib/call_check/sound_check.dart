import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../api/null9_api.dart';
import '../call/call_details.dart';
import '../call/call_service.dart';
import '../call/check_microphone.dart';
import '../call/check_room.dart';
import '../share_check/upload_check.dart';
import '../sounds/sound_player.dart';
import '../voice_input/voice_input.dart';
import 'findings.dart';

enum CheckStep {
  /// Nothing opens or closes until the person starts.
  ready,
  preparing,
  speaking,
  measuring,
  playing,

  /// The person says whether they heard it, because no program can tell.
  asking,
  done,
}

/// Finds out why a call sounds bad: takes a sentence to the server and back, measures the
/// way, and plays the sentence to the person.
///
/// All of it stays in memory on this device, and the sentence only until this ends. It
/// changes no setting. In a call, nobody hears the person from [start] to the result.
class SoundCheck extends ChangeNotifier {
  SoundCheck({
    required this.voice,
    required this.api,
    required this.makeRoom,
    required this.player,
    required this.isMutedByModerator,
    required this.network,
    this.isPhone = false,
  }) {
    _calls.state.addListener(_onCall);
  }

  final VoiceInput voice;
  final Null9Api api;
  final CheckRoom Function() makeRoom;
  final SoundPlayer player;
  final bool Function() isMutedByModerator;
  final Future<Network?> Function() network;
  final bool isPhone;

  /// How long the person can talk.
  static const sentence = Duration(seconds: 6);

  CallService get _calls => voice.calls;

  CheckStep get step => _step;
  var _step = CheckStep.ready;

  /// How loud the microphone is while the person speaks, from 0 to 1.
  ValueListenable<double> get level => _level;
  final _level = ValueNotifier<double>(0);

  /// What was found so far. All of it counts once this is [CheckStep.done].
  Findings get findings => _findings;
  var _findings = const Findings();

  /// Whether the sentence only went around in this device, because the server has no room
  /// for it.
  bool get isOnlyHere => _isOnlyHere;
  var _isOnlyHere = false;

  /// Why it stopped by itself without a result.
  String? get notice => _notice;
  String? _notice;

  /// Someone who hears nobody would not hear themselves either.
  bool get mustUndeafen => _calls.state.value.isDeafened;

  _Run? _run;

  Future<void> start() async {
    if (_run != null || mustUndeafen) return;
    final before = _calls.state.value;
    if (before.phase == CallPhase.joining) return;
    final run = _run = _Run(
      makeRoom(),
      isInCall: before.phase != CallPhase.idle,
    );
    run.pause = _calls.check.pause(onUnmute: () => unawaited(stop()));
    _notice = null;
    _isOnlyHere = false;
    _findings = Findings(
      isMuted: run.isInCall && before.isMuted && !isMutedByModerator(),
      isMutedByModerator: run.isInCall && isMutedByModerator(),
      maySpeak: before.maySpeak,
      isPhone: isPhone,
      voiceKbps: _calls.check.kbps + 12,
    );
    _go(CheckStep.preparing);
    try {
      await voice.test.stop();
      await voice.recorder.stop();
      await _check(run);
    } on _Over {
      // Whoever ended it has cleaned up.
    }
  }

  Future<void> _check(_Run run) async {
    final network = await _unless(run, this.network());
    final problem = await _unless(run, _calls.check.ask());
    final device = problem != null
        ? null
        : await _unless(run, voice.chosenMicrophone());
    CheckPlace? place;
    var isReached = true;
    try {
      // Also without a microphone, to see whether the server answers.
      place = await _unless(run, _begin(run));
    } on ApiException {
      isReached = false;
    }
    _isOnlyHere = isReached && place == null;
    Sentence? said;
    CallDetails? way;
    MicrophoneProblem? missing = problem;
    if (problem == null) {
      try {
        await _unless(run, run.room.open(place, microphone: device));
        _go(CheckStep.speaking);
        said = await _unless(
          run,
          run.room.record(
            sentence,
            onLevel: (level) {
              if (_run == run) _level.value = level;
            },
          ),
        );
        way = run.room.way;
      } on CheckRoomException catch (error) {
        if (_run != run) throw const _Over();
        switch (error.failure) {
          case CheckFailure.notPrivate:
            _level.value = 0;
            _findings = const Findings(isPrivate: false);
            return _finish(run, brokeOff: true);
          case CheckFailure.lost:
            isReached = false;
          case CheckFailure.microphone:
            missing = MicrophoneProblem.missing;
        }
      }
    }
    _level.value = 0;
    unawaited(run.room.close());
    _go(CheckStep.measuring);
    UploadSpeed? upload;
    if (isReached) {
      final check = run.upload = UploadCheck(api.testUpload);
      upload = await _unless(run, check.run());
    }
    final Findings(:isMuted, :isMutedByModerator, :maySpeak, :voiceKbps) =
        _findings;
    _findings = Findings(
      isReached: isReached,
      way: way,
      upload: upload,
      voiceKbps: voiceKbps,
      loudest: said == null ? null : loudestOf(said.levels),
      isDistorted: said?.isDistorted ?? false,
      microphone: missing,
      network: network,
      isPhone: isPhone,
      isMuted: isMuted,
      isMutedByModerator: isMutedByModerator,
      maySpeak: maySpeak,
    );
    if (!isReached) return _finish(run, brokeOff: true);
    if (said == null || said.sound.isEmpty || _isSilent) return _finish(run);
    run.sound = said.sound;
    await _play(run);
  }

  bool get _isSilent => _findings.troubles.contains(Trouble.silent);

  Future<CheckPlace?> _begin(_Run run) async {
    run.hasBegun = true;
    return api.startSoundCheck();
  }

  /// Plays the sentence, and then asks about it.
  Future<void> _play(_Run run) async {
    run.pause?.isQuiet = true;
    _go(CheckStep.playing);
    final playing = run.playing = player.start(
      run.sound!,
      name: 'Sound check',
      speakerId: voice.settings.speakerId,
    );
    await playing.done;
    if (_run != run || run.playing != playing) return;
    run.pause?.isQuiet = false;
    _go(CheckStep.asking);
  }

  Future<void> playAgain() async {
    final run = _run;
    if (run == null || _step != CheckStep.asking) return;
    await _play(run);
  }

  /// What the person says about the sentence.
  void answer(Heard heard) {
    final run = _run;
    if (run == null || _step != CheckStep.asking) return;
    _findings = _findings.withHeard(heard);
    _finish(run);
  }

  void _finish(_Run run, {bool brokeOff = false}) {
    _run = null;
    unawaited(_close(run, opensAgain: !brokeOff));
    _go(CheckStep.done);
  }

  /// Ends it at once, without a result. The microphone is as it was before.
  Future<void> stop([String? why]) async {
    final run = _run;
    if (run == null) return;
    _run = null;
    _notice = why;
    _findings = const Findings();
    _level.value = 0;
    final closing = _close(run, opensAgain: true);
    _go(CheckStep.ready);
    await closing;
  }

  Future<void> _close(_Run run, {required bool opensAgain}) async {
    run.over.complete();
    run.playing?.stop();
    run.sound = null;
    run.upload?.stop();
    // The microphone of the check closes before the one of the call opens.
    await run.room.close();
    if (run.hasBegun) {
      try {
        await api.endSoundCheck().timeout(const Duration(seconds: 3));
      } on Exception {
        // The server ends it by itself.
      }
    }
    await run.pause?.end(opensAgain: opensAgain);
  }

  /// A call that begins or ends takes the microphone with it.
  void _onCall() {
    final run = _run;
    final now = _calls.state.value;
    if (run == null) return;
    if (run.isInCall ? !now.isChecking : now.phase != CallPhase.idle) {
      unawaited(stop('The check stopped, because your call changed.'));
    }
  }

  void _go(CheckStep step) {
    if (_isDisposed) return;
    _step = step;
    notifyListeners();
  }

  /// The answer of [work], unless [run] has ended by then.
  Future<T> _unless<T>(_Run run, Future<T> work) async {
    final answer = await Future.any<Object?>([
      work,
      run.over.future.then((_) => throw const _Over()),
    ]);
    if (_run != run) throw const _Over();
    return answer as T;
  }

  var _isDisposed = false;

  @override
  void dispose() {
    _calls.state.removeListener(_onCall);
    unawaited(stop());
    _isDisposed = true;
    _level.dispose();
    super.dispose();
  }
}

/// From starting it to its result.
class _Run {
  _Run(this.room, {required this.isInCall});

  final CheckRoom room;
  final bool isInCall;
  CallPause? pause;
  bool hasBegun = false;
  UploadCheck? upload;
  SoundPlayback? playing;
  Int16List? sound;
  final over = Completer<void>();
}

class _Over implements Exception {
  const _Over();
}
