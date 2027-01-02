import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:null9/call/call_access.dart';
import 'package:null9/call/call_details.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/check_microphone.dart';
import 'package:null9/call/cover.dart';
import 'package:null9/call/check_room.dart';
import 'package:null9/call/gated_tracks.dart';
import 'package:null9/call/network_changes.dart';
import 'package:null9/call/night_voice.dart';
import 'package:null9/call/noise_removal.dart';
import 'package:null9/call/recording_agreement.dart';
import 'package:null9/call/share_support.dart';
import 'package:null9/call/stream_details.dart';
import 'package:null9/call/streaming.dart';
import 'package:null9/call/viewer_voice.dart';
import 'package:null9/call/voice_sound.dart';
import 'package:null9/call/stream_speaker.dart';
import 'package:null9/call/watching.dart';
import 'package:null9/call/whispers.dart';
import 'package:null9/terminal/terminal_part.dart';
import 'package:null9/terminal/terminals.dart';

import 'call/fake_voice_lift.dart';
import 'call_check/fake_check_room.dart';
import 'fake_cameras.dart';
import 'terminal/fake_terminal.dart';

/// Remembers what the person asked for, and shows what a test says.
class FakeWatching implements Watching {
  @override
  final ValueNotifier<WatchState> state = ValueNotifier(const WatchState());

  final terminalHost = FakeTerminalHost();
  @override
  late final Terminals terminals = Terminals(
    terminalHost,
    program: () => terminalProgram == null ? null : 'null9-terminal',
    start: (_, onAnswer) async => TerminalPart(terminalProgram!, onAnswer),
    read: readFake,
    makeAgreement: (_, onChanged) =>
        terminalAgreement = FakeTerminalAgreement(onChanged),
  );

  /// Null until something needs it.
  FakeTerminalAgreement? terminalAgreement;

  /// Null where this device can have no terminal. Set it before the app starts.
  FakeTerminalProgram? terminalProgram;

  WatchServer? server;

  /// What was asked for, such as `watch channel person`.
  final asked = <String>[];
  String? code;
  final takenOutBy = <String>{};

  @override
  void use(WatchServer? server) => this.server = server;
  @override
  void watch(String channelId, String userId, {String? streamId}) =>
      asked.add(['watch', channelId, userId, ?streamId].join(' '));
  @override
  bool canWatch(String channelId, String userId) =>
      !takenOutBy.contains(userId) &&
      (server?.sharesOf(channelId, userId).isNotEmpty ?? false);
  @override
  bool canWatchStream(String channelId, String streamId) =>
      server?.streamsIn(channelId).containsKey(streamId) ?? false;
  @override
  void tryAgain(WatchedShare share) => asked.add('try again ${share.id}');
  @override
  void watchAnyway(WatchedShare share) => asked.add('anyway ${share.id}');
  @override
  void close(WatchedShare share) => asked.add('close ${share.id}');
  int? preferred;
  @override
  void prefer(WatchedShare? share) => preferred = share?.id;
  @override
  Widget pictureOf(WatchedShare share) =>
      picture?.call(share) ?? Text('picture ${share.id}');
  Widget Function(WatchedShare share)? picture;

  @override
  final DotOnShare ownDot = DotOnShare();
  final dots = <int, DotOnShare>{};
  final points = <PointedDot>[];
  @override
  DotOnShare dotOf(WatchedShare share) => dots[share.id] ??= DotOnShare();
  @override
  void letPoint(ShareDevice? viewer) =>
      asked.add('let point ${viewer?.identity}');
  @override
  void startPointing(WatchedShare share) =>
      asked.add('start pointing ${share.id}');
  @override
  void stopPointing(WatchedShare share) =>
      asked.add('stop pointing ${share.id}');
  @override
  void point(WatchedShare share, PointedDot spot) => points.add(spot);

  @override
  void closePicture(WatchedShare share) =>
      asked.add('close picture ${share.id}');
  @override
  void openPicture(WatchedShare share) => asked.add('open picture ${share.id}');
  @override
  void stopListening() => asked.add('stop listening');

  StreamDetails? details;
  @override
  Stream<StreamDetails?> detailsOf(WatchedShare share) => Stream.value(details);
  @override
  void setVolume(WatchedShare share, double volume) =>
      asked.add('volume ${share.id} $volume');
  @override
  void chooseSize(WatchedShare share, PictureChoice choice) =>
      asked.add('size ${share.id} ${choice.name}');
  @override
  void answer(ShareDevice device, {required bool mayWatch}) =>
      asked.add('answer ${device.identity} $mayWatch');
  @override
  void takeOut(String userId) => asked.add('take out $userId');
  @override
  String? personCode(ShareDevice device) => code;
}

/// Starts streams that nobody can see.
class FakeStreaming implements Streaming {
  @override
  final ValueNotifier<StreamState> state = ValueNotifier(const StreamState());

  /// Set to have the person choose nothing.
  bool choosesNothing = false;
  ShareLimits? limits;
  final started = <(ShareSource, int, int?, int?)>[];
  bool? withSound;
  PickPart? pickPart;
  int stops = 0;
  EncoderChoice? encoder;

  @override
  Future<void> start(
    ShareSource source, {
    required StreamServer server,
    required int frameRate,
    int? width,
    int? height,
    int? maxKbps,
    EncoderChoice encoder = const EncoderChoice(),
    bool withSound = false,
    PickPart? pickPart,
  }) async {
    this.pickPart = pickPart;
    this.encoder = encoder;
    this.withSound = withSound;
    started.add((source, frameRate, height, maxKbps));
    if (choosesNothing) return;
    state.value = StreamState(
      phase: StreamPhase.starting,
      channelId: server.channelId,
    );
    final StreamPlace place;
    try {
      place = await server.begin();
    } catch (_) {
      state.value = const StreamState();
      rethrow;
    }
    state.value = StreamState(
      phase: StreamPhase.live,
      channelId: server.channelId,
      streamId: place.id,
      isEncrypted: true,
      encoder: encoder.encoder == ShareEncoder.automatic
          ? null
          : encoder.encoder,
      hasSound: withSound,
    );
  }

  void hold({required bool isHeld}) {
    final old = state.value;
    state.value = StreamState(
      phase: old.phase,
      channelId: old.channelId,
      streamId: old.streamId,
      isEncrypted: old.isEncrypted,
      hasSound: old.hasSound,
      encoder: old.encoder,
      isHeld: isHeld,
    );
  }

  @override
  void cover(Cover? cover) {
    cards.add(cover);
    showCovering(cover == null ? Covering.off : Covering.coming);
  }

  @override
  SharedPart? sharedPart;

  @override
  void zoom({required bool isOn}) =>
      showCovering(state.value.covering, zooming: isOn ? .on : .off);

  List<CoveringApp> coversFor = const [];
  int checkAgainCount = 0;

  @override
  void coverFor(List<CoveringApp> apps) => coversFor = apps;

  @override
  void checkAgain() => checkAgainCount++;

  /// Says how far the cover is, and whether viewers see only a part.
  void showCovering(
    Covering covering, {
    Zooming? zooming,
    Framing? framing,
    ScreenCheck? check,
  }) {
    final old = state.value;
    state.value = StreamState(
      phase: old.phase,
      channelId: old.channelId,
      streamId: old.streamId,
      isEncrypted: old.isEncrypted,
      hasSound: old.hasSound,
      encoder: old.encoder,
      isHeld: old.isHeld,
      covering: covering,
      zooming: zooming ?? old.zooming,
      framing: framing ?? old.framing,
      check: check ?? old.check,
    );
  }

  /// Every cover that was asked for, or null for taking one away.
  final cards = <Cover?>[];

  /// Set where the person can see what they stream.
  @override
  Widget? preview;

  /// How the picture does now.
  StreamDetails? details;
  bool canMeasure = true;

  /// Set to have it say by itself how it does, as the share part does.
  Stream<StreamDetails?> Function()? says;

  /// Whether someone asks how it does.
  bool isMeasured = false;

  @override
  Stream<StreamDetails?>? measure({required Duration every}) {
    if (!canMeasure) return null;
    if (says case final says?) return says();
    late final StreamController<StreamDetails?> looks;
    Timer? timer;
    looks = StreamController(
      onListen: () {
        isMeasured = true;
        timer = Timer.periodic(every, (_) => looks.add(details));
      },
      onCancel: () {
        isMeasured = false;
        timer?.cancel();
      },
    );
    return looks.stream;
  }

  @override
  Future<void> stop() async {
    stops++;
    state.value = const StreamState();
  }

  @override
  Future<void> limit(ShareLimits limits) async => this.limits = limits;
}

/// Lets nobody hear anything.
class FakeViewerVoice implements ViewerVoice {
  @override
  final ValueNotifier<ViewerVoiceState> state = ValueNotifier(
    const ViewerVoiceState(),
  );
  @override
  bool canTurnOn = true;
  CallException? error;
  @override
  Future<void> turnOn() async {
    if (error case final error?) throw error;
    state.value = const ViewerVoiceState(isOn: true, isReady: true);
  }

  @override
  void turnOff([String? why]) => state.value = ViewerVoiceState(notice: why);
}

/// Lends a microphone that nothing hears, by the same rules as the real one.
class FakeCheckMicrophone implements CheckMicrophone {
  FakeCheckMicrophone(this._calls);

  final FakeCallService _calls;
  FakePause? now;
  MicrophoneProblem? problem;

  @override
  int get kbps => _calls.sound.kbps;

  @override
  CallPause? pause({required void Function() onUnmute}) {
    final state = _calls.state.value;
    if (state.phase != CallPhase.inCall) return null;
    final pause = now = FakePause(_calls, onUnmute, opens: !state.isMuted);
    _calls._change(isMuted: true);
    return pause;
  }

  @override
  Future<MicrophoneProblem?> ask() async => problem;

  /// The next check runs in this one.
  FakeCheckRoom room = FakeCheckRoom();
  @override
  final HeldPlayer player = HeldPlayer();
  int settingsOpened = 0;

  @override
  CheckRoom makeRoom() => room;

  @override
  Future<void> openSettings() async => settingsOpened++;

  @override
  Future<GatedMicrophone> open(
    bool Function() isAllowed, {
    required bool isSent,
    AudioDevice? device,
  }) => throw UnimplementedError();

  @override
  void closed() {}
}

class FakePause implements CallPause {
  FakePause(this._calls, this.onUnmute, {required this.opens});

  final FakeCallService _calls;
  final void Function() onUnmute;
  bool opens;

  @override
  bool isQuiet = false;

  @override
  Future<void> end({required bool opensAgain}) async {
    if (_calls.check.now != this) return;
    _calls.check.now = null;
    _calls._change(isMuted: !(opensAgain && opens));
  }
}

/// A call with no sound, pictures or network.
class FakeCallService implements CallService {
  FakeCallService({
    this.shareSupport = const ShareSupport(
      screens: true,
      windows: true,
      sound: true,
    ),
  });

  @override
  final FakeStreaming streaming = FakeStreaming();
  @override
  final FakeCameras cameras = FakeCameras();

  @override
  final FakeViewerVoice viewerVoice = FakeViewerVoice();

  final voiceLift = FakeVoiceLift();
  @override
  late final nightVoice = NightVoice(lift: voiceLift, onChanged: () {});

  @override
  final ValueNotifier<CallState> state = ValueNotifier(const CallState());

  @override
  final ValueNotifier<CallDetails?> connection = ValueNotifier(null);

  @override
  final ShareSupport shareSupport;

  @override
  final FakeWatching watching = FakeWatching();

  @override
  late final FakeCheckMicrophone check = FakeCheckMicrophone(this);

  int leaveCount = 0;
  final moves = <NetworkKind>[];

  void Function()? onMove;

  @override
  void networkChanged(NetworkKind kind) {
    moves.add(kind);
    onMove?.call();
  }

  int stopShareCount = 0;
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
  int? sharedWidth;
  int? sharedHeight;
  int? sharedKbps;
  bool? isSharedWithSound;
  EncoderChoice? sharedEncoder;
  CardFormats encoders = const {};
  bool isMicrophoneOpen = true;
  NoiseSuppression noiseSuppression = NoiseSuppression.strong;
  ShareLimits shareLimits = const ShareLimits();
  VoiceSound sound = const VoiceSound();
  final volumes = <String, double>{};

  /// The code to compare with someone, by the id of their connection.
  final personCodes = <String, String>{};
  List<AudioDevice> speakerList = const [
    AudioDevice(id: 's1', name: 'Desk speakers'),
    AudioDevice(id: 's2', name: 'Headset speakers'),
  ];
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
      isForMusic: sound.isForMusic,
      people: const [me],
      notPrivate: null,
    );
  }

  @override
  Future<void> leave() async {
    leaveCount++;
    nightVoice.turnOff();
    check.now = null;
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

  MicrophoneTrouble? microphoneTrouble;
  bool evensVoices = false;
  bool hasMicrophoneAlerts = false;

  /// Says that others may hear this person badly.
  void findTrouble(MicrophoneTrouble? trouble) {
    microphoneTrouble = trouble;
    _change();
  }

  /// Says whose encryption does not work, by [CallPerson.id].
  void findOverdue(Set<String> people) => _change(overdue: people);

  @override
  void setEvenVoices(bool isOn) => evensVoices = isOn;
  @override
  void setMicrophoneAlerts(bool isOn) => hasMicrophoneAlerts = isOn;
  bool followsVoices = false;
  @override
  void setFollowsVoices(bool isOn) => followsVoices = isOn;
  @override
  void closeMicrophoneTrouble() => findTrouble(null);

  /// Changes the state as a call does, and leaves the rest of it as it is.
  void _change({
    bool? isMuted,
    bool? isDeafened,
    List<CallPerson>? people,
    List<CallShare>? shares,
    List<RecordingSign>? recordings,
    OwnRecording? Function()? own,
    FinishedRecording? end,
    CallWhispers? whispers,
    PhoneBreak? phone,
    Set<String>? overdue,
    Covering? covering,
    Zooming? zooming,
    Framing? framing,
    ScreenCheck? screen,
  }) {
    final old = state.value;
    final muted = isMuted ?? old.isMuted;
    state.value = CallState(
      phase: old.phase,
      isMuted: muted,
      microphoneProblem: microphoneProblem,
      microphoneTrouble: microphoneTrouble,
      maySpeak: old.maySpeak,
      isDeafened: isDeafened ?? old.isDeafened,
      isMicrophoneOpen: isMicrophoneOpen && !muted,
      isForMusic: sound.isForMusic,
      isChecking: check.now != null,
      opensAfterCheck: check.now?.opens ?? false,
      people: people ?? old.people,
      shares: shares ?? old.shares,
      code: old.code,
      notPrivate: old.notPrivate,
      recordings: recordings ?? old.recordings,
      whispers: whispers ?? old.whispers,
      overdue: overdue ?? old.overdue,
      ownRecording: own == null ? old.ownRecording : own(),
      lastRecording: end ?? old.lastRecording,
      phone: phone ?? old.phone,
      covering: covering ?? old.covering,
      zooming: zooming ?? old.zooming,
      framing: framing ?? old.framing,
      check: screen ?? old.check,
    );
  }

  /// Every cover that was asked for, or null for taking one away.
  final cards = <Cover?>[];

  @override
  void cover(Cover? cover) {
    cards.add(cover);
    showCovering(cover == null ? Covering.off : Covering.coming);
  }

  /// Says how far the cover is.
  void showCovering(Covering covering) => _change(covering: covering);

  @override
  void zoom({required bool isOn}) => showZoom(isOn ? .on : .off);

  void showZoom(Zooming zooming) => _change(zooming: zooming);

  @override
  SharedPart? sharedPart;

  void showFraming(Framing framing) => _change(framing: framing);

  /// What is asked for now, here and for streams.
  List<CoveringApp> coversFor = const [];
  int checkAgainCount = 0;

  @override
  void coverFor(List<CoveringApp> apps) {
    coversFor = apps;
    streaming.coverFor(apps);
  }

  @override
  void checkAgain() => checkAgainCount++;

  /// Says what was found on the shared screen.
  void showCheck(ScreenCheck check) => _change(screen: check);

  /// What [canZoom] answers.
  bool zooms = true;

  @override
  Future<bool> canZoom() async => zooms;

  /// What the real one did, in order.
  final phoneLog = <String>[];

  /// Says what the phone did to the call.
  void showPhone(PhoneBreak phone, {bool? isMuted, bool? isDeafened}) =>
      _change(phone: phone, isMuted: isMuted, isDeafened: isDeafened);

  @override
  void makeWay() {
    phoneLog.add('make way');
    if (streaming.state.value.isOn) streaming.hold(isHeld: true);
    if (state.value.phase == CallPhase.idle) return viewerVoice.turnOff();
    showPhone(const PhoneBreak(isBusy: true), isMuted: true, isDeafened: true);
  }

  @override
  Future<void> endWay({Future<void> Function()? opensAfter}) async {
    phoneLog.add('end way');
    if (state.value.phase == CallPhase.idle) return;
    showPhone(
      const PhoneBreak(microphone: PhoneMicrophone.closed),
      isDeafened: false,
    );
    await opensAfter?.call();
  }

  @override
  void goOnSharing() {
    phoneLog.add('go on');
    streaming.hold(isHeld: false);
    showPhone(const PhoneBreak());
  }

  /// Whether the call is closing, so that muting has no effect.
  bool muteDoesNothing = false;

  /// Whether muting ends in an error.
  bool muteFails = false;

  @override
  Future<void> setMuted(bool muted) async {
    if (muteDoesNothing) return;
    if (check.now case final pause?) {
      pause.opens = !muted;
      _change();
      if (!muted) pause.onUnmute();
      return;
    }
    if (muted && muteFails) throw const CallException('It did not work.');
    if (microphoneProblem case final problem? when !muted) {
      throw CallException(problem.message);
    }
    _change(isMuted: muted);
  }

  @override
  bool canPlacePeople = true;
  @override
  bool preparesPlaces = false;
  Map<String, double>? places;
  @override
  Future<void> setPlaces(Map<String, double>? places) async =>
      this.places = places;
  @override
  final ValueNotifier<PlacingProblem?> placingProblem = ValueNotifier(null);
  int placeLooks = 0;
  @override
  Future<void> lookAtPlaces() async => placeLooks++;

  List<WhisperTarget> whisperTargets = const [];

  /// What the app asked for about whispers, in order.
  final whisperLog = <String>[];

  /// Says what the whispers are now.
  void showWhispers(CallWhispers whispers) => _change(whispers: whispers);

  @override
  Future<void> setWhisperTargets(List<WhisperTarget> targets) async =>
      whisperTargets = targets;
  @override
  Future<void> startWhisper(String keyId) async =>
      whisperLog.add('start $keyId');
  @override
  Future<void> stopWhisper() async => whisperLog.add('stop');
  @override
  Future<void> loseWhisperKey() async => whisperLog.add('lose');
  @override
  Future<void> answerWhisper(
    WhisperDevice device, {
    required bool mayListen,
  }) async => whisperLog.add('answer ${device.identity} $mayListen');
  @override
  Future<void> askAboutWhispersAgain() async => whisperLog.add('ask again');
  double whisperVolume = 1;
  @override
  Future<void> setWhisperVolume(double volume) async => whisperVolume = volume;

  @override
  bool canPlaySounds = true;
  Int16List? playedSound;
  double? soundVolume;
  double soundboardVolume = 1;
  CallException? soundError;

  @override
  Future<void> playSound(
    Int16List sound, {
    double volume = 1,
    SentSound use = SentSound.board,
  }) async {
    if (soundError case final error?) throw error;
    playedSound = sound;
    _use = use;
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

  SentSound? _use;
  @override
  SentSound? get sentSound => soundPosition == null ? null : _use;

  @override
  Future<void> setSoundboardVolume(double volume) async =>
      soundboardVolume = volume;

  @override
  bool canRecord = true;
  CallException? recordingError;
  final confirmed = <String>[];

  /// Shows that these people record, or that nobody does.
  void showRecordings(List<RecordingSign> signs) => _change(recordings: signs);

  /// Goes on with the recording that this device started.
  void goOnRecording({Set<String> missing = const {}}) => _change(
    own: () => OwnRecording(
      path: state.value.ownRecording!.path,
      hasBegun: true,
      missing: missing,
    ),
  );

  void endRecording({String? problem}) {
    final own = state.value.ownRecording!;
    _change(
      recordings: [
        for (final sign in state.value.recordings)
          if (sign.id != 'own') sign,
      ],
      own: () => null,
      end: FinishedRecording(
        path: own.hasBegun ? own.path : null,
        problem: problem,
      ),
    );
  }

  @override
  Future<void> startRecording(String path) async {
    if (recordingError case final error?) throw error;
    _change(
      recordings: [
        ...state.value.recordings,
        RecordingSign(id: 'own', personId: state.value.people.first.id),
      ],
      own: () => OwnRecording(path: path, hasBegun: false, missing: const {}),
    );
  }

  @override
  Future<void> stopRecording() async => endRecording();

  @override
  Duration recordingLength = Duration.zero;

  @override
  void confirmRecording(String recordingId) => confirmed.add(recordingId);

  bool _wasMuted = false;

  @override
  Future<void> setDeafened(bool deafened, {bool staysMuted = false}) async {
    if (deafened) _wasMuted = state.value.isMuted;
    _change(isMuted: deafened || staysMuted || _wasMuted, isDeafened: deafened);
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

  @override
  Stream<double> get voiceLevel => level.stream;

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
  Future<void> setSound(VoiceSound sound) async {
    this.sound = sound;
    // As in a real call, nothing changes on screen before there is one.
    if (state.value.phase != CallPhase.idle) _change();
  }

  @override
  Future<void> limitShare(ShareLimits limits) async => shareLimits = limits;

  @override
  Future<List<AudioDevice>> microphones() async => microphoneList;

  @override
  bool systemMovesMicrophone = false;

  @override
  Future<List<AudioDevice>> speakers() async => speakerList;

  @override
  Future<void> useMicrophone(AudioDevice device) async => microphone = device;

  @override
  Future<void> useSpeaker(AudioDevice device) async => speaker = device;

  @override
  bool canSplitSpeakers = true;

  AudioDevice? streamSpeaker;
  StreamSpeakerState streamSpeakerState = (
    status: StreamSpeakerStatus.playing,
    late: const Duration(milliseconds: 60),
  );

  @override
  Future<void> useStreamSpeaker(AudioDevice? device) async =>
      streamSpeaker = device;

  @override
  Future<StreamSpeakerState> lookAtStreamSpeaker() async => streamSpeakerState;

  @override
  Future<List<ShareSource>> shareSources() async => [
    const ShareSource(id: '0', name: 'Screen 1', kind: ShareKind.screen),
    if (shareSupport.windows)
      const ShareSource(id: '7', name: 'Notes', kind: ShareKind.window),
  ];

  @override
  Future<CardFormats> shareEncoders() async => encoders;

  @override
  Future<void> startShare(
    ShareSource source, {
    required int frameRate,
    int? width,
    int? height,
    int? maxKbps,
    bool withSound = false,
    EncoderChoice encoder = const EncoderChoice(),
    PickPart? pickPart,
  }) async {
    sharedPickPart = pickPart;
    if (shareError case final error?) throw error;
    shared = source;
    sharedFrameRate = frameRate;
    sharedWidth = width;
    sharedHeight = height;
    sharedKbps = maxKbps;
    isSharedWithSound = withSound;
    sharedEncoder = encoder;
    _change(
      shares: const [
        CallShare(id: 'x', name: 'Ana', isMine: true, isEncrypted: true),
      ],
    );
  }

  /// Asks which part of a screen viewers see. Null for a share of all of it.
  PickPart? sharedPickPart;

  /// What [lookAt] shows. Null if it can't.
  ScreenLook? look;

  @override
  Future<bool> lookAt(
    ShareSource source,
    Future<void> Function(ScreenLook look) show,
  ) async {
    final look = this.look;
    if (look != null) await show(look);
    return look != null;
  }

  /// Set while it waits for OBS.
  Completer<bool>? stream;
  String? streamPassword;
  late void Function(String problem) sayProblem;

  @override
  Future<bool> startStream({
    required String password,
    required void Function(String problem) onProblem,
  }) {
    streamPassword = password;
    sayProblem = onProblem;
    return (stream = Completer()).future;
  }

  @override
  Future<void> stopShare() async {
    stopShareCount++;
    if (stream case final stream? when !stream.isCompleted) {
      stream.complete(false);
    }
    _change(shares: const [], covering: Covering.off);
  }

  @override
  Widget pictureOf(CallShare share) => Text('picture ${share.id}');

  /// Set where the person can see what they share.
  @override
  Widget? preview;

  StreamDetails? details;

  /// Whether the device can measure what it shares.
  bool canMeasure = true;
  @override
  Stream<StreamDetails?>? detailsOf(CallShare share) =>
      canMeasure ? Stream.value(details) : null;
}
