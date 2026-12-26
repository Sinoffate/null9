import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:null9/call/call_access.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/noise_removal.dart';
import 'package:null9/call/share_support.dart';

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
  bool isMicrophoneOpen = true;
  NoiseSuppression noiseSuppression = NoiseSuppression.strong;
  ShareLimits shareLimits = const ShareLimits();
  final volumes = <String, double>{};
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
  Future<void> join(CallAccess access, {bool microphoneOpen = true}) async {
    if (joinError case final error?) throw error;
    joined = access;
    state.value = const CallState(phase: CallPhase.joining);
    final leftBefore = leaveCount;
    await holdJoin?.future;
    if (leaveCount != leftBefore) return;
    isMicrophoneOpen = microphoneOpen;
    state.value = const CallState(
      phase: CallPhase.inCall,
      people: [me],
      notPrivate: null,
    );
  }

  @override
  Future<void> leave() async {
    leaveCount++;
    await holdLeave?.future;
    state.value = const CallState();
  }

  @override
  Future<void> setMuted(bool muted) async => state.value = CallState(
    phase: state.value.phase,
    isMuted: muted,
    people: state.value.people,
    notPrivate: state.value.notPrivate,
  );

  @override
  Future<void> setDeafened(bool deafened) async => state.value = CallState(
    phase: state.value.phase,
    isMuted: deafened,
    isDeafened: deafened,
    people: state.value.people,
    notPrivate: state.value.notPrivate,
  );

  @override
  Future<void> setMicrophoneOpen(bool open) async => isMicrophoneOpen = open;

  @override
  Future<void> setNoiseSuppression(NoiseSuppression choice) async =>
      noiseSuppression = choice;

  @override
  Stream<double> get microphoneLevel => level.stream;

  final level = StreamController<double>.broadcast(sync: true);

  @override
  Future<void> setVolume(CallPerson person, double volume) async {
    volumes[person.id] = volume;
    state.value = CallState(
      phase: state.value.phase,
      isMuted: state.value.isMuted,
      isDeafened: state.value.isDeafened,
      delay: state.value.delay,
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
      shares: state.value.shares,
    );
  }

  @override
  Future<void> limitShare(ShareLimits limits) async => shareLimits = limits;

  @override
  Future<List<AudioDevice>> microphones() async => microphoneList;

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
  }) async {
    if (shareError case final error?) throw error;
    shared = source;
    sharedFrameRate = frameRate;
    sharedHeight = height;
    state.value = CallState(
      phase: CallPhase.inCall,
      people: state.value.people,
      notPrivate: state.value.notPrivate,
      shares: const [
        CallShare(id: 'x', name: 'Ana', isMine: true, isEncrypted: true),
      ],
    );
  }

  @override
  Future<void> stopShare() async => state.value = CallState(
    phase: CallPhase.inCall,
    people: state.value.people,
    notPrivate: state.value.notPrivate,
  );

  @override
  Widget pictureOf(CallShare share) => Text('picture ${share.id}');
}
