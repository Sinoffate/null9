import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:null9/call/call_access.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/noise_removal.dart';
import 'package:null9/call/share_support.dart';
import 'package:null9/call/whispers.dart';

/// A call with no sound, pictures or network.
class FakeCallService implements CallService {
  FakeCallService({
    this.shareSupport = const ShareSupport(screens: true, windows: true),
  });

  @override
  final ValueNotifier<CallState> state = ValueNotifier(const CallState());

  @override
  final ShareSupport shareSupport;

  int leaveCount = 0;
  CallAccess? joined;

  /// Holds back leaving until it completes.
  Completer<void>? holdLeave;

  /// Holds back joining until it completes.
  Completer<void>? holdJoin;
  CallException? joinError;
  CallException? shareError;
  AudioDevice? microphone;
  AudioDevice? speaker;
  ShareSource? shared;
  int? sharedFrameRate;
  int? sharedHeight;
  int? sharedKbps;
  bool isMicrophoneOpen = true;
  NoiseSuppression noiseSuppression = NoiseSuppression.strong;
  ShareLimits shareLimits = const ShareLimits();
  final volumes = <String, double>{};

  /// The code to compare with someone, by the id of their connection.
  final personCodes = <String, String>{};
  List<AudioDevice> microphoneList = const [
    AudioDevice(id: 'm1', name: 'Desk microphone'),
    AudioDevice(id: 'm2', name: 'Headset microphone'),
  ];

  static const me = CallPerson(
    id: 'me',
    name: 'Ana',
    isMe: true,
    isMuted: false,
    isEncrypted: true,
  );

  @override
  Future<void> join(
    CallAccess access, {
    bool microphoneOpen = true,
    bool isMuted = false,
    bool isDeafened = false,
  }) async {
    if (joinError case final error?) throw error;
    joined = access;
    state.value = CallState(
      phase: CallPhase.joining,
      isMuted: isMuted || isDeafened,
      isDeafened: isDeafened,
    );
    _wasMuted = isMuted;
    final leftBefore = leaveCount;
    await holdJoin?.future;
    if (leaveCount != leftBefore) return;
    isMicrophoneOpen = microphoneOpen;
    // The person can change these while joining.
    final CallState(isMuted: muted, isDeafened: deafened) = state.value;
    state.value = CallState(
      phase: CallPhase.inCall,
      isMuted: muted || microphoneProblem != null,
      isDeafened: deafened,
      microphoneProblem: microphoneProblem,
      isMicrophoneOpen: microphoneOpen && !muted && microphoneProblem == null,
      people: const [me],
      notPrivate: null,
    );
  }

  @override
  Future<void> leave() async {
    leaveCount++;
    await holdLeave?.future;
    state.value = const CallState();
  }

  /// Joins with this in the way.
  MicrophoneProblem? microphoneProblem;
  int fixCount = 0;
  CallException? fixError;

  /// Says that the microphone is blocked or missing, or works again.
  void findMicrophone(MicrophoneProblem? problem) {
    microphoneProblem = problem;
    _change(isMuted: problem != null ? true : null);
  }

  @override
  Future<void> fixMicrophone() async {
    fixCount++;
    if (fixError case final error?) throw error;
  }

  /// Changes the state as a call does, and leaves the rest of it as it is.
  void _change({
    bool? isMuted,
    bool? isDeafened,
    List<CallPerson>? people,
    List<CallShare>? shares,
  }) {
    final old = state.value;
    final muted = isMuted ?? old.isMuted;
    state.value = CallState(
      phase: old.phase,
      isMuted: muted,
      microphoneProblem: microphoneProblem,
      maySpeak: old.maySpeak,
      isDeafened: isDeafened ?? old.isDeafened,
      isMicrophoneOpen: isMicrophoneOpen && !muted,
      delay: old.delay,
      people: people ?? old.people,
      shares: shares ?? old.shares,
      code: old.code,
      notPrivate: old.notPrivate,
    );
  }

  @override
  Future<void> setMuted(bool muted) async {
    if (microphoneProblem case final problem? when !muted) {
      throw CallException(problem.message);
    }
    _change(isMuted: muted);
  }

  List<WhisperTarget> whisperTargets = const [];

  @override
  Future<void> setWhisperTargets(List<WhisperTarget> targets) async =>
      whisperTargets = targets;
  @override
  Future<void> startWhisper(String keyId) async {}
  @override
  Future<void> stopWhisper() async {}
  @override
  Future<void> loseWhisperKey() async {}
  @override
  Future<void> answerWhisper(
    WhisperDevice device, {
    required bool mayListen,
  }) async {}
  @override
  Future<void> askAboutWhispersAgain() async {}

  @override
  bool canPlaySounds = true;
  Int16List? sound;
  double? soundVolume;
  double soundboardVolume = 1;
  CallException? soundError;

  @override
  Future<void> playSound(Int16List sound, {double volume = 1}) async {
    if (soundError case final error?) throw error;
    this.sound = sound;
    soundVolume = volume;
    soundPosition = Duration.zero;
    _change();
  }

  @override
  Future<void> stopSound() async {
    soundPosition = null;
    _change();
  }

  @override
  Duration? soundPosition;

  @override
  Future<void> setSoundboardVolume(double volume) async =>
      soundboardVolume = volume;

  bool _wasMuted = false;

  @override
  Future<void> setDeafened(bool deafened) async {
    if (deafened) _wasMuted = state.value.isMuted;
    _change(isMuted: deafened || _wasMuted, isDeafened: deafened);
  }

  @override
  Future<void> setMicrophoneOpen(bool open) async {
    isMicrophoneOpen = open;
    _change();
  }

  @override
  Future<void> setNoiseSuppression(NoiseSuppression choice) async =>
      noiseSuppression = choice;

  @override
  Stream<double> get microphoneLevel => level.stream;

  final level = StreamController<double>.broadcast(sync: true);

  @override
  String? personCode(CallPerson person) => personCodes[person.id];

  @override
  Future<void> setVolume(CallPerson person, double volume) async {
    volumes[person.id] = volume;
    _change(
      people: [
        for (final other in state.value.people)
          if (other.id == person.id)
            CallPerson(
              id: other.id,
              name: other.name,
              isMe: other.isMe,
              isMuted: other.isMuted,
              isEncrypted: other.isEncrypted,
              isTalking: other.isTalking,
              volume: volume,
            )
          else
            other,
      ],
    );
  }

  Set<String> prioritySpeakers = const {};
  double othersDuringPriority = 1;

  @override
  Future<void> setPrioritySpeakers(
    Set<String> userIds, {
    required double others,
  }) async {
    prioritySpeakers = userIds;
    othersDuringPriority = others;
  }

  @override
  Future<void> limitShare(ShareLimits limits) async => shareLimits = limits;

  @override
  Future<List<AudioDevice>> microphones() async => microphoneList;

  @override
  bool systemMovesMicrophone = false;

  @override
  Future<List<AudioDevice>> speakers() async => const [
    AudioDevice(id: 's1', name: 'Desk speakers'),
    AudioDevice(id: 's2', name: 'Headset speakers'),
  ];

  @override
  Future<void> useMicrophone(AudioDevice device) async => microphone = device;

  @override
  Future<void> useSpeaker(AudioDevice device) async => speaker = device;

  @override
  Future<List<ShareSource>> shareSources() async => [
    const ShareSource(id: '0', name: 'Screen 1', kind: ShareKind.screen),
    if (shareSupport.windows)
      const ShareSource(id: '7', name: 'Notes', kind: ShareKind.window),
  ];

  @override
  Future<void> startShare(
    ShareSource source, {
    required int frameRate,
    int? height,
    int? maxKbps,
  }) async {
    if (shareError case final error?) throw error;
    shared = source;
    sharedFrameRate = frameRate;
    sharedHeight = height;
    sharedKbps = maxKbps;
    _change(
      shares: const [
        CallShare(id: 'x', name: 'Ana', isMine: true, isEncrypted: true),
      ],
    );
  }

  @override
  Future<void> stopShare() async => _change(shares: const []);

  @override
  Widget pictureOf(CallShare share) => Text('picture ${share.id}');
}
