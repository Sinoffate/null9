import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:call_recorder/call_recorder.dart';
import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart';
import 'package:soundboard/soundboard.dart';

import '../sounds/sound_player.dart';
import '../debug_log/call_entries.dart';
import '../debug_log/debug_log.dart';
import 'call_access.dart';
import 'call_cameras.dart';
import 'call_details.dart';
import 'call_encryption.dart';
import 'call_key_link.dart';
import 'call_room.dart';
import 'call_service.dart';
import 'cameras.dart';
import 'check_microphone.dart';
import 'check_room.dart';
import 'card_encoders.dart';
import 'cover.dart';
import 'covering_app.dart';
import 'gated_tracks.dart';
import 'incoming_tracks.dart';
import 'join_problem.dart';
import 'key_agreement.dart';
import 'kit_share.dart';
import 'leavers.dart';
import 'livekit_check_room.dart';
import 'lost_tracks.dart';
import 'media_keys.dart';
import 'microphone_access.dart';
import 'even_voices.dart';
import 'microphone_level.dart';
import 'microphone_trouble.dart';
import 'microphone_use.dart';
import 'system_microphone.dart';
import 'network_changes.dart';
import 'night_voice.dart';
import 'noise_removal.dart';
import 'overdue.dart';
import 'own_share.dart';
import 'people_in_call.dart';
import 'phone_call.dart';
import 'phone_screen.dart';
import 'received_cameras.dart';
import 'received_shares.dart';
import 'resting_looks.dart';
import 'retry.dart';
import 'priority_volume.dart';
import 'placed_tracks.dart';
import 'recorded_tracks.dart';
import 'recording_agreement.dart';
import 'separate_share.dart';
import 'share_allowance.dart';
import 'share_connection.dart';
import 'share_part.dart';
import 'share_preview.dart';
import 'share_sound_sender.dart';
import 'share_support.dart';
import 'sound_sender.dart';
import 'stream_sender.dart';
import 'stream_details.dart';
import 'stream_speaker.dart';
import 'talking.dart';
import 'tolerant_connectivity.dart';
import 'viewer_voice_sender.dart';
import 'voice_sound.dart';
import 'watch_agreement.dart';
import 'watch_allowance.dart';
import 'watching_shares.dart';
import 'whisper_agreement.dart';
import 'whisper_sound.dart';
import 'whispers.dart';

/// Calls through a LiveKit media server.
///
/// Nothing is sent or played until [CallEncryption] says that encryption works on
/// it. Real call keys come with the design in `docs/call-keys.md`.
class LiveKitCallService implements CallService {
  LiveKitCallService({
    this.openMicrophone = GatedMicrophone.open,
    this.prepareEncryption = _prepareEncryption,
    VoiceCleaner? cleaner,
    this._lift,
    this._sharePart,
    ShareSupport? shareSupport,
    MicrophoneAccess? microphoneAccess,
    SystemMicrophone? systemMicrophone,
    WatchingShares? watching,
    CallCameras? cameras,
  }) : cameras = cameras ?? camerasHere(),
       watching = watching ?? WatchingShares(),
       shareSupport =
           shareSupport ??
           ShareSupport.detect(
             operatingSystem: Platform.operatingSystem,
             environment: Platform.environment,
             hasSharePart: _sharePart != null,
             systemVersion: Platform.operatingSystemVersion,
           ),
       noiseRemoval = NoiseRemoval(cleaner ?? VoiceCleaner()),
       systemMicrophone = systemMicrophone ?? SystemMicrophone.ofThisSystem() {
    this.microphoneAccess =
        microphoneAccess ?? MicrophoneAccess.ofThisSystem(microphones);
    // The kit's own log can contain server addresses and message details.
    setLoggingLevel(LoggerLevel.kOFF);
    this.cameras.onChanged = _refresh;
    this.watching.onKeysChanged = () {
      _onShareKeys();
      streaming.keysChanged();
      viewerVoice.keysChanged();
    };
    if (this.shareSupport.isPhone) {
      void tellPhone() => PhoneCall.tell(switch (state.value) {
        // Before that, the person may not have allowed the microphone yet.
        CallState(phase: CallPhase.inCall || CallPhase.reconnecting) &&
            final call =>
          switch (call.phone) {
            PhoneBreak(isBusy: true) => PhoneCall.phoneBusy,
            PhoneBreak(microphone: PhoneMicrophone.closed) =>
              PhoneCall.mutedByPhone,
            _ when call.isMuted || !call.maySpeak => PhoneCall.muted,
            _ => PhoneCall.open,
          },
        _ when viewerVoice.state.value.isOn => PhoneCall.viewers,
        _ => PhoneCall.none,
      });
      state.addListener(tellPhone);
      viewerVoice.state.addListener(tellPhone);
      this.watching.state.addListener(
        () => PhoneCall.tellListening(this.watching.state.value.isListening),
      );
    }
    // It can also start behind a dark screen, or beside the clock.
    _onLifecycle(WidgetsBinding.instance.lifecycleState);
    AppLifecycleListener(onStateChange: _onLifecycle);
    if (Platform.isLinux &&
        ConnectivityPlatform.instance is! TolerantConnectivity) {
      ConnectivityPlatform.instance = TolerantConnectivity(
        ConnectivityPlatform.instance,
      );
    }
  }

  void _onLifecycle(AppLifecycleState? state) {
    watching.isOffScreen = isOffScreen(state);
    // On a computer, the overlay in a game still shows who is talking.
    _isOffScreen = shareSupport.isPhone && isOffScreen(state);
  }

  /// Whether this is a phone that shows nothing of the app now.
  bool _isOffScreen = false;

  @override
  final ValueNotifier<CallState> state = ValueNotifier(const CallState());

  @override
  final ValueNotifier<CallDetails?> connection = ValueNotifier(null);

  @override
  final ShareSupport shareSupport;

  @override
  final WatchingShares watching;

  @override
  final CallCameras cameras;

  @override
  late final StreamSender streaming = StreamSender(
    watching: watching,
    support: shareSupport,
    sharePart: _sharePart,
    encoders: _encoders,
    hasBuiltInNoiseRemoval: () =>
        _microphone?.hasBuiltInNoiseRemoval ?? noiseRemoval.isBuiltIn,
  );

  @override
  late final ViewerVoiceSender viewerVoice = ViewerVoiceSender(
    watching: watching,
    source: _VoiceForViewers(this),
  );

  @override
  late final nightVoice = NightVoice(
    onChanged: () {
      final before = noiseRemoval.inUse;
      noiseRemoval.isForSoftVoice = nightVoice.isOn;
      if (noiseRemoval.inUse != before) unawaited(_changeNoiseRemoval());
    },
    lift: _lift,
  );
  final VoiceLift? _lift;

  @override
  late final CheckMicrophone check = _MicrophoneForCheck(this);
  _Pause? _pause;

  /// The program that shares under Wayland, if the app comes with it.
  final String? _sharePart;

  CallEncryption? _encryption;
  CallKeyLink? _keys;

  /// How the connection to the media server is doing. The keys can still be missing.
  CallPhase _connection = CallPhase.idle;
  Room? _room;
  EventsListener<RoomEvent>? _events;
  GatedMicrophone? _microphone;
  GatedScreen? _share;
  WhisperSound? _whispers;
  SoundSender? _sounds;
  bool _wasPlayingSound = false;

  final _recorder = const CallRecorder();
  late final _recorded = RecordedTracks(_recorder);

  /// The file that this call is recorded to, from asking for it until it is closed.
  String? _recordingPath;

  /// Whether sound may get into it.
  bool _isRecording = false;
  FinishedRecording? _lastRecording;
  Future<void> _finishing = Future.value();

  /// How loud the sounds of others are.
  double _soundboardVolume = 1;
  double _whisperVolume = 1;

  /// The sound of what we share, if the person wants that sent too.
  ShareSoundSender? _shareSound;
  CallConnections? _connections;

  /// The keys of what we share, whichever way it is sent. Null in a test call.
  OwnShare? _ownShare;

  /// The publications of [_share] that ended only so that it can have another name.
  final _renamed = <String>{};
  Future<void> _publishing = Future.value();

  /// The shares of others that come in over the connection of the call.
  ReceivedShares? _received;
  Timer? _checks;
  Timer? _looks;
  Talking _talking = Talking();
  final _leavers = Leavers();
  bool _isLooking = false;
  bool _isMuted = false;
  bool _isDeafened = false;
  bool _wasMutedBeforeDeafened = false;
  bool _isMicrophoneOpen = true;

  /// Set from [makeWay] until nothing opens by itself any more.
  _Way? _way;
  bool get _isPhoneBusy => !(_way?.isOver ?? true);
  PhoneMicrophone _afterPhone = PhoneMicrophone.asItWas;
  bool _isShareHeld = false;

  /// What viewers should see instead of what this person shares.
  Cover? _cover;
  Timer? _openAgain;

  MicrophoneProblem? _problem;
  bool _isLookingAtMicrophone = false;
  int _ticks = 0;

  /// Null for the one that the system picks.
  AudioDevice? _microphoneInUse;
  CallMeter _meter = CallMeter();
  Duration _measuredAt = Duration.zero;
  int _attempt = 0;

  /// Whether a moderator took the microphone away since this person began to join.
  bool _wasDropped = false;
  final _overdue = Overdue();
  final _volumes = <String, double>{};

  /// The volume that each track is played at, by the media library's name for it. One that
  /// is not in here is at 1.
  final _played = <String, double>{};

  /// By user id.
  Set<String> _prioritySpeakers = const {};
  final _priority = PriorityVolume();
  Timer? _priorityMoves;
  final _even = EvenVoices();
  final _trouble = TroubleWatch(
    wants: (wants) => MicrophoneUse.shared.wantsTrouble = wants,
    heard: () => MicrophoneUse.trouble.heard,
  );

  /// Where this person put others, by user id. Null while that is off.
  Map<String, double>? _places;
  final _placed = PlacedTracks();

  VoiceSound _sound = const VoiceSound();

  /// What the microphone's track sends at most, or null while that is not certain.
  int? _voiceKbps;
  bool _isSettingBitrate = false;
  int _shareFrameRate = 30;
  int? _shareWidth;
  int? _shareHeight;
  int? _shareKbps;
  PictureSize? _shareSource;
  num _shareSettledAt = 0;
  ShareEncoding? _shareEncoding;
  ShareLimits _shareLimits = const ShareLimits();
  List<WhisperTarget> _whisperTargets = const [];

  /// The whisper key that is down, or may be.
  String? _whisperKey;
  bool _isWhisperKeyLost = false;

  /// Runs for a moment after a whisper key was released.
  Timer? _whisperEnds;

  /// The microphone hands over sound a little late, and removing noise adds to that. What
  /// was said before the release must not reach the call.
  static const _whisperTail = Duration(milliseconds: 200);

  /// A share by [_sharePart], from choosing to the end of the program.
  SeparateShare? _separateShare;
  Future<SharePlace?> Function({required bool withSound})? _askToShare;
  Future<CallStream?> Function()? _beginStream;
  ShareAllowance _allowance = ShareAllowance();

  /// A stream can't be made smaller for the voice, so it pauses instead.
  WatchAllowance _streamPauses = WatchAllowance();
  final _clock = Stopwatch()..start();
  num _voiceReports = 0;
  String? _shareNotice;

  @visibleForTesting
  final Future<GatedMicrophone> Function(
    bool Function() isAllowed, {
    bool builtInNoiseRemoval,
  })
  openMicrophone;

  @visibleForTesting
  late final MicrophoneAccess microphoneAccess;

  final SystemMicrophone systemMicrophone;

  @override
  bool get systemMovesMicrophone => systemMicrophone.canMove;

  @visibleForTesting
  final NoiseRemoval noiseRemoval;

  @visibleForTesting
  final Future<CallEncryption> Function(CallAccess access) prepareEncryption;

  static Future<CallEncryption> _prepareEncryption(CallAccess access) =>
      switch (access.testKey) {
        final key? => CallEncryption.withTestKey(key),
        null => CallEncryption.withKeyForEach(access.identity),
      };

  /// The connection itself, so that tests can break it.
  @visibleForTesting
  Room? get room => _room;

  @visibleForTesting
  CallEncryption? get encryption => _encryption;

  @override
  Future<void> join(
    CallAccess access, {
    bool microphoneOpen = true,
    bool isMuted = false,
    bool isDeafened = false,
  }) async {
    if (state.value.phase != CallPhase.idle) {
      throw const CallException('You are already in a call.');
    }
    _isMuted = isMuted || isDeafened;
    _isDeafened = isDeafened;
    _wasMutedBeforeDeafened = isMuted;
    _wasDropped = false;
    _forgetPhone();
    _showJoining(NotPrivate.agreeing);
    _isMicrophoneOpen = microphoneOpen;
    // Unmuting there would open it for the viewers too, and they may have forgotten them.
    if (_isMuted) viewerVoice.turnOff();
    _microphoneInUse = null;
    _problem = null;
    _meter = CallMeter();
    _talking = Talking();
    _allowance = ShareAllowance();
    _streamPauses = WatchAllowance();
    _shareNotice = null;
    _askToShare = access.askToShare;
    _beginStream = access.beginStream;
    _isLooking = false;
    _lastRecording = null;
    _played.clear();
    _priority.reset();
    _even.reset();
    _trouble.start();
    _connection = CallPhase.joining;
    _overdue.clear();
    // Leaving can happen during any wait below. Then stop, and close whatever
    // was opened since.
    final attempt = _openingFor = ++_attempt;
    bool isCancelled() => attempt != _attempt;
    _callChannelId = access.keys?.channelId;
    viewerVoice.check();
    Room? room;
    var problem = _notSetUp;
    try {
      final encryption = await prepareEncryption(access);
      if (isCancelled()) return await encryption.dispose();
      _encryption = encryption;
      encryption
        ..onChanged = () {
          if (_encryption == encryption) _refresh();
        }
        ..onSendingFailed = () {
          if (_encryption != encryption) return;
          // The server has ended the connection, so nothing is sent any more, and
          // nothing can be checked. The room says why in a moment.
          if (_room case final room? when hasEnded(room)) return;
          _end(_stopped, trouble: CallTrouble.encryption);
        };

      if (access.keys case final channel?) {
        problem = _noKeys;
        encryption.hasKeys = false;
        final keys = await CallKeyLink.open(
          channel: channel,
          me: access.identity,
          encryption: encryption,
          onChanged: () {
            if (_encryption == encryption) _onKeysChanged();
          },
          onWhispersChanged: () {
            if (_encryption == encryption) _onWhispersChanged();
          },
          onRecordingEnded: (why) {
            if (_encryption == encryption) {
              unawaited(_finishRecording(_whyEnded(why)));
            }
          },
        );
        if (isCancelled()) return keys.close();
        _keys = keys;
        await keys.join();
        if (isCancelled()) return;
        if (keys.phase != KeyPhase.ready) {
          problem = _keyProblem(keys) ?? problem;
          throw CallException(problem);
        }
        // Nobody may be recorded before they saw the sign.
        if (keys.recordings.signs.isNotEmpty) {
          _isMuted = true;
          _way?.mayOpen = false;
        }
        _showJoining(null);
      }

      problem = _notSetUp;
      // The options mark what we send as encrypted. The manager does the work.
      final connections = _connections = CallConnections(
        decrypt: encryption.decrypt,
        encrypt: encryption.encrypt,
      );
      room = _room = callRoom(
        RoomOptions(
          encryption: E2EEOptions(keyProvider: encryption.keyProvider),
          // A share can go out again under another name. See [_onUnpublished].
          stopLocalTrackOnUnpublish: false,
        ),
        connections,
        isForMusic: () => _sound.isForMusic,
      );
      // The server sees this, so it must not tell anyone who has a place.
      final areVoicesStereo = preparesPlaces && canPlacePeople;
      connections.isStereo = (track) =>
          areVoicesStereo || isShareSoundIn(room!, track);
      connections.isWatched = (track) => encryption.isWatched(room!, track);
      connections.setNewer = encryption.setNewer;
      await encryption.takeOver(room);
      if (isCancelled()) return;
      _listen(room);

      try {
        await room.connect(
          access.server,
          access.token,
          connectOptions: callConnection,
        );
      } catch (error) {
        debugLog.add(CallRefused(error));
        problem = joinProblem(error);
        rethrow;
      }
      if (isCancelled()) return await room.disconnect();
      if (_keys != null) {
        _received = ReceivedShares(
          room,
          encryption,
          isDeafened: () => _hearsNobody,
        );
      }
      _receiveAll(room);

      problem = 'Could not use the microphone.';
      if (_maySpeak) {
        await _startMicrophone(room, isCancelled);
      } else {
        await _dropMicrophone();
      }
      if (isCancelled()) return;
      // They can also end just before there is a room to close.
      if (_keys case final keys? when _keyProblem(keys) != null) {
        problem = _keyProblem(keys)!;
        throw CallException(problem);
      }
    } catch (_) {
      if (isCancelled()) {
        await room?.disconnect();
        final CallState(:notice, :trouble) = state.value;
        if (notice != null) throw CallException(notice, trouble: trouble);
        return;
      }
      final isBroken = _keys?.phase == KeyPhase.notPrivate;
      final trouble = isBroken ? CallTrouble.brokenRule : _troubleOf(problem);
      await _close(
        CallState(
          notPrivate: isBroken ? NotPrivate.brokenRule : NotPrivate.agreeing,
        ),
      );
      throw CallException(problem, trouble: trouble);
    }
    _openingFor = null;
    _checks = Timer.periodic(const Duration(seconds: 2), (_) {
      _measureDelay();
      _lookAtVoice();
      _applyShareLimits();
      _applyNoiseRemoval();
      _applyBitrate();
      _lookAtMicrophone();
      _lookAtRecording();
      if (_places != null) unawaited(lookAtPlaces());
      final room = _room;
      if (room != null) _encryption?.checkReadable(_publications(room));
      if (_overdue.isWaiting) _refresh();
    });
    _looks = Timer.periodic(const Duration(milliseconds: 150), (timer) {
      if (!_mayLookLess || timer.tick % _restingLooks == 0) {
        unawaited(_lookWhoIsTalking());
      } else {
        // No priority speaker is there, so this only keeps the volumes right.
        _followPriority(isHeard: false);
      }
    });
    _sounds = SoundSender(
      room: room,
      encryption: _encryption!,
      connections: _connections!,
      mayPublish: () => _maySpeak,
      isSending: _isSending,
      hasBuiltInNoiseRemoval: () => noiseRemoval.isBuiltIn,
      onChanged: () {
        if (_room == room) _refresh();
      },
    );
    _refresh(CallPhase.inCall);
    if (_keys case final keys?) {
      watching.useCall(_InCall(this, keys));
      final encryption = _encryption!;
      unawaited(
        cameras.useCall(
          CameraCall(
            room: room,
            encryption: encryption,
            me: keys.me,
            people: () => keys.people,
            isConnected: () =>
                _room == room &&
                _connection == CallPhase.inCall &&
                encryption.hasKeys,
          ),
        ),
      );
      _whispers = WhisperSound(
        agreement: keys.whispers,
        room: room,
        encryption: _encryption!,
        channelId: keys.channelId,
        openMicrophone: _openForWhisper,
        access: keys.channel.whisperAccess,
        mayPublish: () => _maySpeak,
        isHeld: (keyId) =>
            keyId == _whisperKey &&
            !_isWhisperKeyLost &&
            !_isPhoneBusy &&
            _pause == null,
        onChanged: () {
          if (_room == room) _refresh();
        },
      );
      keys.whispers.setTargets(_whisperTargets);
    }
  }

  @override
  Future<void> leave() => _close(const CallState());

  /// How long going over to another network may take. After that it is an ordinary cut.
  static const _longestMove = Duration(seconds: 5);

  /// Runs while the call goes over to another network.
  Timer? _move;

  /// Whether the connection has said that it is being made anew, since the last move.
  bool _hasLeft = false;

  @override
  void networkChanged(NetworkKind kind) {
    _move?.cancel();
    // The kit may have noticed first.
    _hasLeft = _connection == CallPhase.reconnecting;
    _move = _hasLeft || _connection == CallPhase.inCall
        ? Timer(_longestMove, _endMove)
        : null;
    // Before anything is sent over the new network.
    _keys?.networkChanged();
    watching.networkChanged();
    unawaited(moveRooms(kind));
    _refresh();
  }

  void _endMove() {
    if (_move == null) return;
    _move?.cancel();
    _move = null;
    _refresh();
  }

  Future<void> _end(
    String notice, {
    CallTrouble? trouble,
    bool wasTakenOut = false,
    bool wasLost = false,
  }) async {
    if (_room == null) return;
    await _close(
      CallState(
        notice: notice,
        trouble: trouble,
        wasTakenOut: wasTakenOut,
        wasLost: wasLost,
        notPrivate: trouble == CallTrouble.brokenRule
            ? NotPrivate.brokenRule
            : NotPrivate.agreeing,
      ),
    );
  }

  /// Nothing is sent or played yet, but the person can already mute and deafen themselves.
  void _showJoining(NotPrivate? notPrivate) => state.value = CallState(
    phase: CallPhase.joining,
    isMuted: _isMuted,
    isDeafened: _isDeafened,
    notPrivate: notPrivate,
    phone: _phone,
  );

  void _onKeysChanged() {
    final keys = _keys;
    _refresh();
    if (_received != null) watching.callChanged();
    if (keys == null || _room == null) return;
    if (_keyProblem(keys) case final problem?) {
      unawaited(
        _end(
          problem,
          trouble: keys.phase == KeyPhase.notPrivate
              ? CallTrouble.brokenRule
              : null,
        ),
      );
    }
  }

  static const _notSetUp = 'Could not set up encryption.';
  static const _noKeys = 'Could not agree on keys with the others. Try again.';
  static const _stopped = 'Encryption stopped working, so you left the call.';

  static CallTrouble? _troubleOf(String problem) => switch (problem) {
    _notSetUp || _noKeys => CallTrouble.encryption,
    _ => null,
  };

  /// Why there will be no more keys, or null while there still may be.
  static String? _keyProblem(CallKeyLink keys) => switch (keys.phase) {
    KeyPhase.joining || KeyPhase.ready => null,
    KeyPhase.ended => whyCallEnded(keys.reason),
    KeyPhase.notPrivate =>
      'You left the call, because the server broke a rule that keeps calls '
          'private.',
  };

  /// Closes everything, and then shows [after]. By then, the person may already
  /// have left or joined again. Then this says nothing.
  Future<void> _close(CallState after) async {
    // Leaving must not open a microphone that was muted.
    if (_isMuted && _isInCall) viewerVoice.turnOff();
    final attempt = ++_attempt;
    _pause = null;
    _forgetPhone();
    final devices = [_microphone, _share];
    final room = _room;
    final events = _events;
    final encryption = _encryption;
    final keys = _keys;
    final ownShare = _ownShare;
    // Anything below may take long, or never finish.
    for (final device in devices) {
      device?.mediaStreamTrack.enabled = false;
    }
    final recording = _finishRecording();
    final whispers = _whispers?.close();
    _whispers = null;
    final sounds = _sounds?.close();
    _sounds = null;
    final shareSound = _shareSound?.close();
    _shareSound = null;
    _connections = null;
    encryption?.stopAttaching();
    _checks?.cancel();
    _looks?.cancel();
    _move?.cancel();
    _move = null;
    _priorityMoves?.cancel();
    _priorityMoves = null;
    _trouble.stop();
    _room = null;
    nightVoice.turnOff();
    _applyPlaces();
    _callChannelId = null;
    _forgetConnection();
    _events = null;
    _encryption = null;
    _keys = null;
    _microphone = null;
    _level.lose();
    _share = null;
    _ownShare = null;
    _received?.stop();
    _received = null;
    for (final id in _played.keys) {
      StreamSpeaker.shared.forget(id).ignore();
    }
    _played.clear();
    ownShare?.keys.stop();
    final separateShare = _separateShare;
    _separateShare = null;
    unawaited(separateShare?.stop());
    keys?.close();
    // What we watch there goes on without the call.
    watching.useCall(null);
    final camera = cameras.useCall(null);
    streaming.leftCall();
    // Stop these first. The room only knows the ones it already sends.
    for (final device in devices) {
      await _briefly(device?.stop());
    }
    await _briefly(camera);
    await _briefly(whispers);
    await _briefly(sounds);
    await _briefly(recording);
    await _briefly(shareSound);
    // It has a key of this call until then.
    await _briefly(separateShare?.ended);
    // A new call may be using it by now.
    if (attempt == _attempt && !viewerVoice.isOn) noiseRemoval.stop();
    _level.follow();
    viewerVoice.check();
    await _briefly(events?.dispose());
    await _briefly(_takeApart(room, encryption));
    if (attempt == _attempt) state.value = after;
  }

  /// Never takes the encryption away from a connection that is still open.
  static Future<void> _takeApart(Room? room, CallEncryption? encryption) async {
    await room?.disconnect();
    await encryption?.dispose();
    await room?.dispose();
  }

  /// Waits for a step of leaving, but not for long: a step that gets stuck or fails must
  /// not keep the person in the call. It may still finish later.
  static Future<void> _briefly(Future<void>? step) async {
    try {
      await step?.timeout(const Duration(seconds: 3));
    } catch (_) {
      // The devices are off already, so nothing is sent any more.
    }
  }

  void _listen(Room room) {
    final events = _events = room.createListener();
    _leavers.follow(room);
    // A call that is ending must not change the next one.
    void on<E extends RoomEvent>(void Function(E event) react) =>
        events.on<E>((event) {
          if (_room == room) react(event);
        });
    on<TrackPublishedEvent>((event) => _receive(event.publication));
    on<TrackSubscribedEvent>((event) => _onReceiving(room, event));
    on<TrackUnsubscribedEvent>((_) {
      _onTracksChanged(room);
      _onSharesChanged();
    });
    on<LocalTrackPublishedEvent>((event) {
      // A share that is sent again starts at full size.
      if (event.publication.track == _share) {
        _shareEncoding = null;
        _shareSettledAt = 0;
      }
      // A microphone that is sent again starts with the bitrate from before.
      if (event.publication.track == _microphone) _voiceKbps = null;
      _onTracksChanged(room);
    });
    on<LocalTrackUnpublishedEvent>((event) {
      _whispers?.lost(event.publication.track);
      _sounds?.lost(event.publication.track);
      _onUnpublished(event.publication);
      _onTracksChanged(room);
    });
    on<TrackUnpublishedEvent>((_) => _onSharesChanged());
    on<ParticipantConnectedEvent>((_) => _refresh());
    on<ParticipantDisconnectedEvent>((_) => _refresh());
    on<ParticipantNameUpdatedEvent>((_) => _refresh());
    on<ParticipantPermissionsUpdatedEvent>((event) {
      final isOver = event.participant is LocalParticipant && !_maySpeak;
      // The server let go of the microphone already.
      if (isOver) {
        unawaited(_dropMicrophone());
      }
      if (event.participant is LocalParticipant && !_maySendShareSound) {
        _endShareSound(_withoutSound);
      }
      if (event.participant is LocalParticipant) _onMaySpeak();
      _whispers?.update();
      _refresh();
    });
    on<TrackMutedEvent>((event) {
      // Whoever runs the call can mute someone too.
      if (event.publication.track == _microphone) _isMuted = true;
      _whispers?.lost(event.publication.track);
      _sounds?.lost(event.publication.track);
      _shareSound?.lost(event.publication.track);
      cameras.onMuted(event.publication.track);
      _refresh();
    });
    on<TrackStreamStateUpdatedEvent>(
      (event) => cameras.onHeld(
        event.publication,
        isHeld: event.streamState == StreamState.paused,
      ),
    );
    on<TrackUnmutedEvent>((_) => _refresh());
    on<RoomResumingEvent>((_) {
      _hasLeft = true;
      _refresh(CallPhase.reconnecting);
    });
    on<RoomReconnectingEvent>((_) {
      // Everything starts anew, so this is no longer a move that nobody notices.
      _move?.cancel();
      _move = null;
      // Every track is sent again on a new connection, so check them again.
      _encryption?.checkEverythingAgain();
      _refresh(CallPhase.reconnecting);
    });
    on<RoomReconnectedEvent>((_) {
      _refresh(CallPhase.inCall);
      _receiveAll(room, isNew: true);
      unawaited(
        recoverLostTracks(
          room,
          isWanted: _isWanted,
          isCurrent: () => _room == room,
        ),
      );
      _onTracksChanged(room);
    });
    on<RoomDisconnectedEvent>((event) {
      debugLog.add(CallDisconnected(event.reason));
      _end(
        switch (event.reason) {
          DisconnectReason.duplicateIdentity =>
            'You joined this call from somewhere else.',
          DisconnectReason.participantRemoved =>
            'You were removed from the call.',
          DisconnectReason.roomDeleted => 'The call was ended.',
          _ => 'The connection was lost.',
        },
        wasTakenOut: event.reason == DisconnectReason.participantRemoved,
        wasLost: !const {
          DisconnectReason.duplicateIdentity,
          DisconnectReason.participantRemoved,
          DisconnectReason.roomDeleted,
        }.contains(event.reason),
      );
    });
  }

  /// Any change can make both sides agree on codecs again, so check them.
  void _onTracksChanged(Room room) {
    unawaited(_encryption?.checkCodecsAgain(_publications(room)));
    _refresh();
  }

  // Receiving

  /// The kit announces only what appears while connected, so ask for the rest.
  void _receiveAll(Room room, {bool isNew = false}) {
    room.remoteParticipants.values
        .expand((person) => person.trackPublications.values)
        .forEach(_receive);
    if (isNew) {
      _received?.askAgain();
      cameras.askAgain();
    }
  }

  Future<void> _subscribe(RemoteTrackPublication publication) async {
    final owner = _encryption?.ownerOf(publication);
    // A whisper can end while its track is on the way. The track then got no keys, and
    // would never get those of the next one.
    if (Whisper.isName(publication.name) &&
        owner != null &&
        owner != publication.name) {
      await publication.unsubscribe();
    }
    await publication.subscribe();
  }

  void _receive(RemoteTrackPublication publication) {
    final isWanted = _isWanted(publication);
    if (isWanted) unawaited(_subscribe(publication));
    _refresh();
    if (!isWanted) _onSharesChanged();
  }

  /// The media server has something else, or a share of ours has other keys.
  void _onSharesChanged() {
    if (_received != null) watching.callChanged();
  }

  /// Pictures are not wanted here: [_received] asks for those that someone watches.
  bool _isWanted(RemoteTrackPublication publication) =>
      publication.encryptionType != EncryptionType.kNone &&
      (Whisper.isName(publication.name)
          ? publication.source == TrackSource.microphone &&
                (_encryption?.isReceiving(
                      publication.name,
                      sender: publication.participant.identity,
                    ) ??
                    false)
          : publication.source == TrackSource.microphone ||
                // A test call has no keys for each share.
                publication.source == TrackSource.screenShareVideo &&
                    _keys == null);

  Future<void> _onReceiving(Room room, TrackSubscribedEvent event) async {
    _onTracksChanged(room);
    await _applyVolumes();
  }

  // Sending

  /// Opens the microphone and sends it, muted if the person is. With a problem, it stays
  /// off, and the person can still listen.
  Future<void> _startMicrophone(Room room, bool Function() isCancelled) async {
    final problem = await _findProblem(microphoneAccess.ask);
    if (isCancelled()) return;
    _problem = problem;
    if (problem != null || !_maySpeak) return _dropMicrophone();
    noiseRemoval.start();
    GatedMicrophone? opened;
    final microphone = await openMicrophone(
      () => _mayTalk && _microphone == opened && _isSending(opened),
      builtInNoiseRemoval: noiseRemoval.isBuiltIn,
    );
    opened = microphone;
    // A moderator can mute this person during any wait below.
    bool isDropped() => _microphone != microphone;
    try {
      if (isCancelled()) return;
      _microphone = microphone;
      _level.follow();
      // Opening one makes the library go back to the first device.
      final device = _microphoneInUse ?? await systemMicrophone.toOpen();
      if (isCancelled() || isDropped()) return;
      if (device != null) await useMicrophone(device);
      if (isCancelled() || isDropped()) return;
      if (_isMuted) await microphone.muteByPerson();
      if (_maySpeak && !isDropped()) await _send(room, microphone);
      // They can have muted themselves since.
      if (_isMuted && !microphone.muted) await microphone.muteByPerson();
    } catch (_) {
      if (isCancelled() || _maySpeak && !isDropped()) rethrow;
    } finally {
      if (isCancelled()) {
        await microphone.stop();
      } else if (isDropped()) {
        await _stopSending(room, microphone);
      } else if (!_maySpeak) {
        await _dropMicrophone();
      }
    }
  }

  /// Not knowing must not keep anyone from talking.
  Future<MicrophoneProblem?> _findProblem(
    Future<MicrophoneProblem?> Function() find,
  ) async {
    try {
      return await find();
    } catch (_) {
      return null;
    }
  }

  /// Looks at once, for whoever knows that the answer is another one now.
  void lookAtMicrophone() {
    _looksNow = true;
    unawaited(_lookAtMicrophone());
  }

  /// Kept while a look is not possible yet, such as while joining.
  bool _looksNow = false;

  /// Notices that the person allowed or blocked the microphone, or plugged one in or out.
  Future<void> _lookAtMicrophone() async {
    final room = _room;
    // Unmuting looks for itself.
    if (room == null || _isLookingAtMicrophone || _openingFor != null) return;
    // On Windows this opens the device for a moment, so do it less when all is well.
    if (!_looksNow &&
        _problem == null &&
        (_microphone == null || ++_ticks % 5 != 0)) {
      return;
    }
    _looksNow = false;
    _isLookingAtMicrophone = true;
    final problem = await _findProblem(microphoneAccess.look);
    _isLookingAtMicrophone = false;
    if (_room != room || _openingFor != null) return;
    await _setProblem(problem);
    // That answer may be from before.
    if (_looksNow) await _lookAtMicrophone();
  }

  Future<void> _setProblem(MicrophoneProblem? problem) async {
    if (problem == _problem) return;
    _problem = problem;
    // The one that comes back can be another one.
    if (problem == MicrophoneProblem.missing) _microphoneInUse = null;
    if (problem != null && _microphone != null) return _dropMicrophone();
    _refresh();
  }

  @override
  Future<void> fixMicrophone() async {
    final room = _room;
    switch (_problem) {
      case null || MicrophoneProblem.missing || MicrophoneProblem.listens:
        return;
      case MicrophoneProblem.refused:
        final problem = await _findProblem(microphoneAccess.ask);
        if (_room == room && _openingFor == null) await _setProblem(problem);
      case MicrophoneProblem.blocked:
        await _openMicrophoneSettings();
    }
  }

  Future<void> _openMicrophoneSettings() async {
    var isOpen = false;
    try {
      isOpen = await microphoneAccess.openSettings();
    } catch (_) {
      // Some systems have no such page.
    }
    if (!isOpen) {
      throw const CallException(
        'Could not open the settings. Look for the microphone in the privacy '
        'settings of your system.',
      );
    }
  }

  /// Turns the microphone off after a moderator muted this person, or when the system
  /// takes it away. Only their own unmuting opens one again.
  Future<void> _dropMicrophone() async {
    _isMuted = _wasMutedBeforeDeafened = _wasDropped = true;
    _closedByOther();
    final microphone = _microphone;
    _microphone = null;
    _level.lose();
    _refresh();
    if (microphone != null) await _stopSending(_room, microphone);
  }

  Future<void> _stopSending(Room? room, GatedMicrophone microphone) async {
    final person = room?.localParticipant;
    final sid = person?.trackPublications.values
        .where((publication) => publication.track == microphone)
        .firstOrNull
        ?.sid;
    await microphone.stop();
    if (sid != null) await person?.removePublishedTrack(sid);
  }

  /// The server, or the kit, can let go of something that we send too. Then nothing may
  /// stay open.
  void _onUnpublished(LocalTrackPublication publication) {
    final track = publication.track;
    if (track == null || _renamed.remove(publication.sid)) return;
    _shareSound?.lost(track);
    cameras.lost(track);
    unawaited(track.stop());
    if (track != _share) return;
    _endShareSound();
    _share = null;
    _encryption?.forgetTrack(track);
    _ownShare?.keys.stop();
  }

  /// Sending a microphone needs to begin anew after [_dropMicrophone].
  Future<void> _unmuteAnew() async {
    final room = _room;
    if (room == null) return;
    if (!_maySpeak) {
      throw const CallException('You may not speak in this call.');
    }
    final attempt = _openingFor = _attempt;
    _isMuted = false;
    try {
      await _startMicrophone(room, () => attempt != _attempt);
    } catch (_) {
      if (attempt != _attempt) return;
      await _dropMicrophone();
      throw const CallException('Could not use the microphone.');
    } finally {
      if (_openingFor == attempt) _openingFor = null;
    }
    if (attempt != _attempt) return;
    _refresh();
    if (_problem case final problem?) throw CallException(problem.message);
  }

  /// The attempt that is joining or unmuting. It opens the microphone, and nothing else
  /// may open another meanwhile.
  int? _openingFor;

  bool get _maySpeak => _isAllowedToSpeak(_room?.localParticipant);

  static bool _isAllowedToSpeak(Participant? person) =>
      _mayPublish(person, 'MICROPHONE');

  /// The server allows this only to people who may speak too.
  bool get _maySendShareSound =>
      _mayPublish(_room?.localParticipant, 'SCREEN_SHARE_AUDIO');

  static bool _mayPublish(Participant? person, String source) {
    final may = person?.permissions;
    if (may == null) return true;
    // An empty list stands for every source.
    return may.canPublish &&
        (may.canPublishSources.isEmpty ||
            may.canPublishSources.any((one) => one.name == source));
  }

  Future<void> _send(Room room, GatedMicrophone microphone) =>
      room.localParticipant!.publishAudioTrack(
        microphone,
        publishOptions: AudioPublishOptions(
          encoding: AudioEncoding(maxBitrate: _wantedKbps * 1000),
        ),
      );

  @override
  Future<void> setSound(VoiceSound sound) async {
    if (sound == _sound) return;
    final isOther = sound.isForMusic != _sound.isForMusic;
    _sound = sound;
    noiseRemoval.isForMusic = _trouble.isForMusic = sound.isForMusic;
    final room = _room;
    if (room == null) return;
    _refresh();
    await _applyBitrate();
    if (!isOther || _room != room) return;
    // Someone who is still joining may have started it already.
    noiseRemoval.start();
    // What is not being sent yet is agreed on when it is.
    if (_microphone?.sender != null) await agreeAgain(room);
    await _applyNoiseRemoval();
  }

  /// Without silence detection, a closed microphone would send as much as an open one.
  int get _wantedKbps => _sound.isForMusic && !_mayTalk ? 6 : _sound.kbps;

  /// Changes only the bitrate of the track that is being sent, never the track.
  Future<void> _applyBitrate() async {
    if (_isSettingBitrate) return;
    _isSettingBitrate = true;
    try {
      while (true) {
        final sender = _microphone?.sender;
        final wanted = _wantedKbps;
        if (sender == null || wanted == _voiceKbps) return;
        // Name only what changes. The library refuses a change to anything else.
        final isDone = await sender.setParameters(
          rtc.RTCRtpParameters(
            encodings: [rtc.RTCRtpEncoding(maxBitrate: wanted * 1000)],
          ),
        );
        if (!isDone) return;
        // It can have been sent anew meanwhile. Then look again.
        if (_microphone?.sender == sender) _voiceKbps = wanted;
      }
    } catch (_) {
      // The connection is being rebuilt. The next check tries again.
    } finally {
      _isSettingBitrate = false;
    }
  }

  @override
  Future<void> setMuted(bool muted) async {
    _closedByOther();
    // Nothing opens it while the phone is in use, and it is closed already.
    if (_isPhoneBusy) return _refresh();
    await _setMuted(muted);
  }

  Future<void> _setMuted(bool muted) async {
    if (_pause case final pause?) {
      pause.opens = !muted;
      _refresh();
      if (!muted) pause.onUnmute();
      return;
    }
    final track = _microphone;
    if (track == null) {
      final isJoining = _openingFor == _attempt;
      if (isJoining || muted) {
        // The microphone starts out this way, unless there is none any more.
        _isMuted = muted || _isMuted && _wasDropped;
        if (_room != null) return _refresh();
        if (isJoining) _showJoining(state.value.notPrivate);
        return;
      }
      return _unmuteAnew();
    }
    _isMuted = muted;
    // Close the microphone first, without waiting for the server.
    _refresh();
    if (muted) {
      await track.muteByPerson();
    } else {
      await track.unmuteByPerson();
    }
    _isMuted = track.muted;
    _refresh();
  }

  @override
  Future<void> setDeafened(bool deafened, {bool staysMuted = false}) async {
    if (deafened == _isDeafened || _isPhoneBusy) return;
    if (_room == null && _openingFor != _attempt) return;
    if (_pause case final pause?) {
      _isDeafened = deafened;
      // Hearing the others again must not open the microphone either.
      if (deafened) pause.opens = false;
      return _refresh();
    }
    if (_afterPhone == PhoneMicrophone.closed) {
      // That is still why they are muted.
      _way?.mayOpen = false;
    } else {
      _closedByOther();
    }
    if (deafened) _wasMutedBeforeDeafened = _isMuted;
    _isDeafened = deafened;
    await _setMuted(
      deafened ||
          staysMuted ||
          _wasMutedBeforeDeafened ||
          (_microphone?.isMutedByOthers ?? false),
    );
  }

  // The phone of this person

  PhoneBreak get _phone => PhoneBreak(
    isBusy: _isPhoneBusy,
    wasDeafened: _isPhoneBusy && _way!.wasDeafened,
    microphone: _afterPhone,
    isShareHeld: _isShareHeld && _share != null,
  );

  @override
  void makeWay() {
    streaming.isHeld = true;
    if (state.value.phase == CallPhase.idle) {
      return viewerVoice.turnOff(
        'Viewers can\'t hear you any more, because your phone rang.',
      );
    }
    if (_isPhoneBusy) return;
    _openAgain?.cancel();
    final pause = _pause;
    final isOpen = pause?.opens ?? (!_isMuted && (_room == null || _maySpeak));
    final wasClosed = _afterPhone == PhoneMicrophone.closed;
    _way = _Way(
      wasDeafened: _isDeafened,
      closedIt: isOpen || wasClosed,
      // A check for bad sound has the microphone. It is not certain what comes of that.
      mayOpen: isOpen && pause == null,
    );
    _afterPhone = PhoneMicrophone.asItWas;
    // That ends the check.
    _pause = null;
    _isMuted = _isDeafened = true;
    _sounds?.stop();
    _showPhone();
    _microphone?.muteByPerson().ignore();
    cameras.turnOff(CameraEnd.phoneRang).ignore();
  }

  @override
  Future<void> endWay({Future<void> Function()? opensAfter}) async {
    final way = _way;
    if (way == null || way.isOver) return;
    way.isOver = true;
    _isDeafened = way.wasDeafened;
    _isShareHeld = _share != null;
    if (way.closedIt && (_room == null || _maySpeak)) {
      _afterPhone = PhoneMicrophone.closed;
    }
    _showPhone();
    final attempt = _attempt;
    bool mayOpen() =>
        attempt == _attempt &&
        _way == way &&
        way.mayOpen &&
        !_isDeafened &&
        _maySpeak &&
        !(_microphone?.isMutedByOthers ?? false);
    try {
      if (opensAfter == null || !mayOpen()) return;
      await opensAfter();
      if (!mayOpen()) return;
      await setMuted(false);
      if (attempt != _attempt || _isMuted || _isPhoneBusy) return;
      _afterPhone = PhoneMicrophone.openAgain;
      _openAgain = Timer(const Duration(seconds: 10), () {
        _afterPhone = PhoneMicrophone.asItWas;
        _refresh();
      });
      _refresh();
    } catch (_) {
      if (attempt == _attempt && _isMuted && _maySpeak) {
        _afterPhone = PhoneMicrophone.closed;
        _refresh();
      }
      rethrow;
    } finally {
      if (_way == way) _way = null;
    }
  }

  @override
  void goOnSharing() {
    if (_isPhoneBusy) return;
    _isShareHeld = false;
    streaming.isHeld = false;
    _refresh();
  }

  /// The person, a moderator or the system decides about the microphone from here on.
  void _closedByOther() {
    _openAgain?.cancel();
    _afterPhone = PhoneMicrophone.asItWas;
    _way
      ?..closedIt = false
      ..mayOpen = false;
  }

  void _forgetPhone() {
    _openAgain?.cancel();
    _way = null;
    _afterPhone = PhoneMicrophone.asItWas;
    _isShareHeld = false;
  }

  void _showPhone() {
    _refresh();
    // Before there is a room, that changes nothing.
    if (_room == null && state.value.phase == CallPhase.joining) {
      _showJoining(state.value.notPrivate);
    }
  }

  @override
  Future<void> setMicrophoneOpen(bool open) async {
    _isMicrophoneOpen = open;
    _refresh();
  }

  @override
  Future<void> setNoiseSuppression(NoiseSuppression choice) {
    noiseRemoval.choice = choice;
    return _changeNoiseRemoval();
  }

  Future<void> _changeNoiseRemoval() async {
    // Someone who is still joining may have started it already.
    if (_room == null && !viewerVoice.isOn) return;
    noiseRemoval.start();
    await _applyNoiseRemoval();
  }

  /// Runs every few seconds too, because this device can turn out to be too slow for
  /// the strong one.
  Future<void> _applyNoiseRemoval() async {
    await _sounds?.followNoiseRemoval();
    await _whispers?.forEachTrack((track) async {
      if (track.hasBuiltInNoiseRemoval == noiseRemoval.isBuiltIn) return;
      try {
        await track.setBuiltInNoiseRemoval(noiseRemoval.isBuiltIn);
      } catch (_) {
        // As below.
      }
      _refresh();
    });
    final microphone = _microphone;
    if (microphone == null) {
      await _shareSound?.followNoiseRemoval();
      await streaming.followNoiseRemoval();
    }
    if (!_isReopening &&
        microphone?.hasBuiltInNoiseRemoval != !noiseRemoval.isBuiltIn) {
      await viewerVoice.followNoiseRemoval();
    }
    if (microphone == null || _isReopening) return;
    if (microphone.hasBuiltInNoiseRemoval == noiseRemoval.isBuiltIn) return;
    _isReopening = true;
    try {
      await _shareSound?.pause();
      await streaming.pauseSound();
      await viewerVoice.pause();
      await _level.stop();
      await microphone.setBuiltInNoiseRemoval(noiseRemoval.isBuiltIn);
    } catch (_) {
      // The connection is being rebuilt. The next check tries again.
    } finally {
      _isReopening = false;
      unawaited(_shareSound?.followNoiseRemoval());
      unawaited(streaming.followNoiseRemoval());
      unawaited(viewerVoice.followNoiseRemoval());
    }
    if (_microphone != microphone) {
      // The call ended or a moderator muted them meanwhile, so nothing else closes
      // what was just opened.
      await microphone.stop();
      _level.follow();
      return;
    }
    _level.follow();
    _refresh();
  }

  bool _isReopening = false;

  /// Whether nothing of the others is played.
  bool get _hearsNobody =>
      _isDeafened || _isPhoneBusy || (_pause?.isQuiet ?? false);

  bool get _mayTalk =>
      !_isMuted &&
      !_isPhoneBusy &&
      _pause == null &&
      _isMicrophoneOpen &&
      // The whole call would hear what is being whispered.
      _whisperKey == null &&
      _whisperEnds == null;

  /// Whether this device is in a call or on its way in.
  bool get _isInCall => _room != null || _openingFor == _attempt;
  String? _callChannelId;

  @override
  Stream<double> get microphoneLevel => _level.shown;

  @override
  Stream<double> get voiceLevel => _level.forVoice;

  late final _level = MicrophoneLevel(
    microphone: () => _microphone ?? viewerVoice.microphone,
    isMuted: () => _isMuted && _isInCall,
    // Whoever opens the microphone again follows it when it is open.
    isReopening: () => _isReopening,
  );

  // Sounds

  @override
  bool get canPlaySounds => SoundboardOutput.isSupported;

  @override
  Future<void> playSound(
    Int16List sound, {
    double volume = 1,
    SentSound use = SentSound.board,
  }) async {
    final sounds = _sounds;
    if (sounds == null) throw const CallException('You are not in a call.');
    await sounds.play(sound, volume: volume, use: use);
  }

  @override
  Future<void> stopSound() async {
    _sounds?.stop();
    _refresh();
  }

  @override
  Duration? get soundPosition => _sounds?.position;

  @override
  SentSound? get sentSound => _sounds?.use;

  @override
  Future<void> setSoundboardVolume(double volume) async {
    _soundboardVolume = volume;
    await _applyVolumes();
  }

  // Recording

  @override
  bool get canRecord => CallRecorder.isSupported;

  @override
  Duration get recordingLength =>
      _isRecording ? _recorder.length : Duration.zero;

  @override
  void confirmRecording(String recordingId) =>
      _keys?.recordings.confirm(recordingId);

  @override
  Future<void> startRecording(String path) async {
    final keys = _keys;
    if (keys == null || _room == null) {
      throw const CallException('You are not in a call.');
    }
    // The sign of the last one is still there until its file is closed.
    await _finishing;
    if (_keys != keys || _recordingPath != null) return;
    _recordingPath = path;
    _lastRecording = null;
    _refresh();
    bool isOver() => _keys != keys || _recordingPath != path;
    final why = await keys.recordings.start();
    if (isOver()) return;
    if (why != null) {
      _recordingPath = null;
      _refresh();
      throw CallException(_whyEnded(why));
    }
    await Future<void>.delayed(recordingLead);
    // The person or the server can have ended it meanwhile.
    if (isOver()) return;
    try {
      _recorder.start(path);
    } on RecorderException catch (error) {
      _recordingPath = null;
      keys.recordings.stop();
      _refresh();
      throw CallException(switch (error.problem) {
        RecorderProblem.diskFull => 'The disk is full.',
        RecorderProblem.alreadyThere => 'There is a file with that name.',
        RecorderProblem.failed => 'Could not write to that folder.',
      });
    }
    _isRecording = true;
    _refresh();
  }

  @override
  Future<void> stopRecording() => _finishRecording();

  static String _whyEnded(RecordingEnd why) => switch (why) {
    RecordingEnd.notAllowed =>
      'The owner of this server asks people not to record calls.',
    RecordingEnd.noServer =>
      'The Null9 server can\'t be reached, so the others can\'t be told '
          'about a recording.',
    RecordingEnd.endedByServer =>
      'The server ended it. Its owner may ask people not to record calls.',
  };

  /// Nothing gets into the file any more when this returns, and it is closed when the
  /// future completes. The sign stays until then. [problem] is why, if the person did not
  /// ask for it.
  Future<void> _finishRecording([String? problem]) {
    final done = _closeRecording(problem);
    return _finishing = Future.wait([_finishing, done]);
  }

  Future<void> _closeRecording(String? problem) async {
    final path = _recordingPath;
    if (path == null) return;
    final recordings = _keys?.recordings;
    final wasRecording = _isRecording;
    _recordingPath = null;
    _isRecording = false;
    _recorded.take(const {});
    if (wasRecording) await _recorder.stop();
    if (wasRecording || problem != null) {
      _lastRecording = FinishedRecording(
        path: wasRecording ? path : null,
        problem: problem,
      );
    }
    recordings?.stop();
    _refresh();
  }

  /// Notices when nothing more can be written.
  void _lookAtRecording() {
    if (!_isRecording) return;
    final problem = switch (_recorder.problem) {
      null => null,
      RecorderProblem.diskFull => 'The disk is full.',
      _ => 'The file could not be written.',
    };
    if (problem != null) unawaited(_finishRecording(problem));
  }

  /// Lets into the file what this person hears, and what the others hear of them.
  void _record() {
    final room = _room;
    final recordings = _keys?.recordings;
    if (!_isRecording || room == null || recordings?.mine == null) return;
    _recorded.take({
      // These are switched off while nobody may hear them. Whoever is deafened is muted
      // too, but can still play sounds, which they would not hear here.
      for (final publication
          in room.localParticipant?.audioTrackPublications ??
              const <LocalTrackPublication<LocalAudioTrack>>[])
        if (publication.track case final track?
            when track == _microphone || track is GatedSound && !_isDeafened)
          ?track.mediaStreamTrack.id: 1,
      for (final person in room.remoteParticipants.values)
        for (final publication in person.audioTrackPublications)
          ?publication.track?.mediaStreamTrack.id: _recordedVolume(
            person,
            publication,
            recordings!.seen,
          ),
    });
  }

  /// Whose sound it is, and whether it is a whisper, both depend on the keys that it was
  /// decrypted with. So the media server has no say in who is recorded.
  double _recordedVolume(
    RemoteParticipant person,
    TrackPublication publication,
    Set<String> seen,
  ) =>
      _isDeafened ||
          !_isOpen(publication) ||
          !mayRecord(_encryption?.ownerOf(publication), seen: seen)
      ? 0
      : _volumeOf(person, publication, others: _priority.now);

  /// Whether a track carries sounds. This goes by the keys that open it, so the media
  /// server can't pass off a voice as that, or the other way round. Only a test call has one
  /// key for both.
  bool _isSoundboard(TrackPublication publication) =>
      switch (_encryption?.ownerOf(publication)) {
        final owner? when _keys != null => isSoundKey(owner),
        _ => publication.name == SoundSender.trackName,
      };

  @override
  Future<List<ShareSource>> shareSources() async {
    if (shareSupport.desktopOffers) {
      return const [
        ShareSource(
          id: '',
          name: 'Choose a screen or window',
          kind: ShareKind.screen,
        ),
      ];
    }
    if (shareSupport.isPhone) {
      return [
        const ShareSource(id: '', name: 'Screen', kind: ShareKind.screen),
        // Nobody can choose it here. It says that Android offers it.
        if (await PhoneScreen.canBeOneApp())
          const ShareSource(id: '', name: 'One app', kind: ShareKind.window),
      ];
    }
    try {
      final sources = await rtc.desktopCapturer.getSources(
        types: [
          if (shareSupport.screens) rtc.SourceType.Screen,
          if (shareSupport.windows) rtc.SourceType.Window,
        ],
      );
      return [
        for (final (index, source) in sources.indexed)
          ShareSource(
            id: source.id,
            name: source.name.isEmpty ? 'Screen ${index + 1}' : source.name,
            kind: source.type == rtc.SourceType.Window
                ? ShareKind.window
                : ShareKind.screen,
          ),
      ];
    } catch (_) {
      throw const CallException('Could not list the screens and windows.');
    }
  }

  late final _encoders = CardEncoders(shareSupport, _sharePart);

  @override
  Future<CardFormats> shareEncoders() => _encoders.find();

  /// Shares with the encoder of the graphics card. False if that did not work, and the kit
  /// has to do it.
  Future<bool> _shareOnCard(
    Room room,
    PartSource source,
    EncoderChoice encoder, {
    required bool withSound,
    PickPart? pickPart,
  }) async {
    SeparateShare? share;
    final bool hasBegun;
    try {
      hasBegun = await _startSeparateShare(
        room,
        begin: (started) {
          share = started;
          return started.start(
            _partLimits(started),
            source: source,
            encoder: encoder,
            pickPart: pickPart,
            apps: _apps,
          );
        },
      );
    } on CallException {
      if (share == null) return false;
      rethrow;
    }
    if (hasBegun) {
      if (withSound) {
        await _startShareSound(
          room,
          window: source.isWindow ? '${source.id}' : null,
        );
      }
      return true;
    }
    // Null means that the person stopped it, or that the window is gone.
    if (share == null || await share!.ended == null) return true;
    if (_room != room || _share != null || _separateShare != null) return true;
    _shareNotice = null;
    return false;
  }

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
    final room = _room;
    if (room == null || _share != null || _separateShare != null) return;
    if (streaming.state.value.isOn) {
      throw const CallException('You are streaming already. Stop that first.');
    }
    _isShareHeld = false;
    watching.sharedPlace = placeOf(source);
    _setCover(null);
    _shareFrameRate = frameRate;
    _shareWidth = width;
    _shareHeight = height;
    _shareKbps = maxKbps;
    _shareSource = null;
    _shareSettledAt = 0;
    _shareNotice = null;
    PartSource? onCard;
    if (_keys != null) {
      try {
        onCard = await _encoders.sourceFor(
          source,
          encoder,
          mustCheck: _apps.isNotEmpty,
        );
        await watching.prepare();
      } catch (_) {
        throw const CallException('Could not share that.');
      }
      if (_room != room || _share != null || _separateShare != null) return;
    }
    if (shareSupport.desktopOffers) {
      final hasBegun = await _startSeparateShare(
        room,
        begin: (share) => share.start(
          _partLimits(share),
          encoder: encoder,
          pickPart: pickPart,
        ),
      );
      if (withSound && hasBegun) await _startShareSound(room);
      return;
    }
    if (onCard != null &&
        await _shareOnCard(
          room,
          onCard,
          encoder,
          withSound: withSound,
          pickPart: pickPart,
        )) {
      return;
    }
    // The kit knows nothing of parts.
    if (pickPart != null) throw const CallException(noPartOfScreen);
    // And it can't tell what is open.
    if (_apps.isNotEmpty && source.kind == ShareKind.screen) {
      throw const CallException(noCheckOfScreen);
    }
    final encoding = _shareEncoding = _shareLimits.apply(
      frameRate: frameRate,
      sourceHeight: null,
      mostKbps: maxKbps,
    );
    GatedScreen? track;
    try {
      track = await GatedScreen.open(
        ScreenShareCaptureOptions(
          sourceId: source.id,
          maxFrameRate: encoding.frameRate.toDouble(),
        ),
        () => _isSending(_share) && _maySendShare,
      );
      if (track == null) return;
      if (_room != room || _share != null) {
        await track.stop();
        return;
      }
      _share = track;
      unawaited(
        track.endedByPhone?.then((end) {
          if (_share == track) return _endShare(whyScreenEnded(end, 'share'));
        }),
      );
      if (_keys == null) {
        _publishing = _publishShare(room, track);
      } else {
        // What went wrong with the share before says nothing about this one.
        _publishing = _publishing.onError((_, _) {});
        await _shareWithKeys(
          _KitPicture(this, room, track),
          isOver: () => _share != track,
        );
        if (_share != track) return;
      }
      await _publishing;
    } catch (_) {
      if (_share == track) _share = null;
      _ownShare?.keys.stop();
      _ownShare = null;
      await track?.stop();
      throw const CallException('Could not share that.');
    }
    await _applyShareLimits();
    _refresh();
    if (withSound && _share == track) {
      await _startShareSound(
        room,
        window: source.kind == ShareKind.window ? source.id : null,
      );
    }
  }

  /// Sends sound beside the picture that is shared now. If that does not work, the share
  /// goes on without it, and the person hears why.
  Future<void> _startShareSound(Room room, {String? window}) async {
    final own = _ownShare;
    if (_room != room || own == null || !_maySendShareSound) return;
    const stopped =
        'You share without sound now, because sending it stopped working.';
    late final ShareSoundSender sound;
    sound = _shareSound = ShareSoundSender(
      room: room,
      connections: _connections!,
      encryption: _encryption!,
      maySend: () =>
          _maySendShareSound &&
          own == _ownShare &&
          own.maySendSound &&
          (_cover?.keepsSound ?? true),
      hasBuiltInNoiseRemoval: () =>
          _microphone?.hasBuiltInNoiseRemoval ?? noiseRemoval.isBuiltIn,
      onChanged: () {
        if (_room == room) _refresh();
      },
      onFailed: () {
        if (_shareSound == sound) _endShareSound(stopped);
      },
    );
    try {
      await sound.start(window: window);
    } on CallException catch (error) {
      if (_shareSound == sound) _endShareSound(error.message);
      return;
    }
    if (_shareSound != sound || _ownShare != own) return;
    own.addSound(
      sound,
      onFailed: () {
        if (_shareSound == sound) _endShareSound(stopped);
      },
    );
    _refresh();
  }

  /// Ends the sound of what we share, and says why if the share goes on.
  void _endShareSound([String? why]) {
    final sound = _shareSound;
    if (sound == null) return;
    _shareSound = null;
    unawaited(sound.close());
    _ownShare?.removeSound();
    _shareNotice = why ?? _shareNotice;
    _refresh();
  }

  Future<void> _publishShare(Room room, GatedScreen track, [String? name]) {
    final encoding = _shareEncoding!;
    return room.localParticipant!.publishVideoTrack(
      track,
      publishOptions: VideoPublishOptions(
        name: name,
        videoCodec: 'vp8',
        simulcast: false,
        backupVideoCodec: const BackupVideoCodec(enabled: false),
        screenShareEncoding: VideoEncoding(
          maxFramerate: encoding.frameRate,
          maxBitrate: encoding.bitrate,
        ),
      ),
    );
  }

  /// Starts the keys of a share, which [picture] then uses. With [isWithSound], it sends
  /// the sound too. Does nothing if the share [isOver] before the server has answered.
  Future<void> _shareWithKeys(
    ShareOutput picture, {
    required bool Function() isOver,
    bool isWithSound = false,
  }) async {
    final stream = await _beginStream?.call();
    if (isOver()) return stream?.end();
    final keys = watching.share(_keys!.channel.channelId, streamId: stream?.id);
    if (keys == null) {
      stream?.end();
      throw StateError('This device shares already.');
    }
    if (stream != null) unawaited(keys.ended.then((_) => stream.end()));
    final own = _ownShare = OwnShare(
      keys: keys,
      encryption: _encryption!,
      picture: picture,
      isWithSound: isWithSound,
      onChanged: _refresh,
      onFailed: () =>
          _endShare('Your share ended, because its encryption did not work.'),
    );
    if (keys.end != null) _onShareKeys();
    if (_ownShare != own) throw StateError('There are no keys for a share.');
  }

  ShareEncoder? get _shareEncoder {
    if (!shareSupport.encodesOnCard) return null;
    if (_separateShare case final share?) return share.encoder;
    return _share == null ? null : ShareEncoder.processor;
  }

  /// Without keys of their own, such as in a test call, shares use those of the call.
  bool get _maySendShare =>
      !_isSharePaused && (_ownShare?.maySend ?? _keys == null);

  /// Whether what the kit captures has to stay here.
  bool get _isSharePaused => _isPhoneBusy || _isShareHeld || _cover != null;

  @override
  void cover(Cover? cover) {
    final separate = _separateShare;
    if (separate == null
        ? _share == null
        : separate.isStream || separate.height == null) {
      return;
    }
    _setCover(cover);
    separate?.cover(cover);
    _refresh();
  }

  void _setCover(Cover? cover) {
    _cover = cover;
    _restPointing();
  }

  /// Nobody points at a picture that viewers don't see.
  void _restPointing() => watching.restPointing(
    rests: _cover != null || (_separateShare?.check.isHiding ?? false),
  );

  @override
  void zoom({required bool isOn}) {
    _separateShare?.zoom(isOn: isOn);
    _refresh();
  }

  List<CoveringApp> _apps = const [];

  @override
  void coverFor(List<CoveringApp> apps) {
    _apps = apps;
    _separateShare?.coverFor(apps);
    streaming.coverFor(apps);
  }

  @override
  void checkAgain() => _separateShare?.checkAgain();

  @override
  Future<bool> canZoom() => _encoders.canZoom();

  @override
  SharedPart? get sharedPart => _separateShare?.sharedPart;

  @override
  Future<bool> lookAt(
    ShareSource source,
    Future<void> Function(ScreenLook look) show,
  ) => _encoders.lookAt(source, show);

  Covering get _covering => switch ((_cover, _separateShare, _share)) {
    (null, _, _) || (_, null, null) => Covering.off,
    (_, final separate?, _) => separate.covering,
    _ => Covering.stopped,
  };

  /// The keys of what we share or watch have changed.
  void _onShareKeys() {
    final own = _ownShare;
    if (own == null) return;
    own.update();
    _separateShare?.fitViewers(own.keys.formats);
    // Before anyone hears of it, the picture has stopped if it has to.
    if (own.keys.end case final end?) {
      unawaited(_endShare(whyShareEnded(end)));
    } else {
      _refresh();
    }
  }

  /// Ends what we share, and says why. Null if the person knows.
  Future<void> _endShare(String? why) async {
    _endShareSound();
    final own = _ownShare;
    final share = _share;
    if (own == null && share == null && _separateShare == null) return;
    _shareNotice = why ?? _shareNotice;
    _ownShare = null;
    own?.keys.stop();
    if (_separateShare case final separate?) {
      _refresh();
      return unawaited(separate.stop());
    }
    if (share == null) return _refresh();
    final person = _room?.localParticipant;
    _share = null;
    share.mediaStreamTrack.enabled = false;
    _refresh();
    // The media library crashes when a track ends while it is being published.
    await _publishing.onError((_, _) {});
    final sid = person?.videoTrackPublications
        .where((publication) => publication.track == share)
        .firstOrNull
        ?.sid;
    await share.stop();
    try {
      if (sid != null) await person?.removePublishedTrack(sid);
    } catch (_) {
      // The connection is being rebuilt. The publication is gone already.
    }
    _encryption?.forgetTrack(share);
  }

  String get _withoutSound =>
      'You share without sound now, because you may not '
      '${_maySpeak ? 'send the sound of a share' : 'speak'}.';

  /// The server closes the connection of a stream when it takes its sound away, and then
  /// lets the picture in alone. To get the sound back, we have to connect again.
  void _onMaySpeak() {
    final share = _separateShare;
    final hasSound = _maySendShareSound;
    if (share == null || !share.isStream || hasSound == _streamHadSound) return;
    _streamHadSound = hasSound;
    if (share.height == null) return;
    if (hasSound) {
      share.connectAgain();
    } else {
      _shareNotice = _withoutSound;
    }
  }

  bool _streamHadSound = true;

  @override
  Future<bool> startStream({
    required String password,
    required void Function(String problem) onProblem,
  }) async {
    final room = _room;
    if (room == null || _share != null || _separateShare != null) return false;
    _setCover(null);
    _shareNotice = null;
    _streamHadSound = _maySendShareSound;
    try {
      await watching.prepare();
    } catch (_) {
      throw const CallException('Could not take a stream.');
    }
    if (_room != room || _share != null || _separateShare != null) return false;
    SeparateShare? share;
    final hasBegun = await _startSeparateShare(
      room,
      begin: (started) {
        share = started;
        return started.receive(
          _partLimits(started),
          port: CallService.streamPort,
          password: password,
        );
      },
      onProblem: (problem) {
        if (share?.height == null) return onProblem(problem);
        _shareNotice = problem;
        _refresh();
      },
    );
    if (hasBegun || share == null) return hasBegun;
    if (await share!.ended case final why?) throw CallException(why);
    return false;
  }

  /// Has a program of its own capture and send it. [begin] tells it what. False if it ended
  /// before that.
  Future<bool> _startSeparateShare(
    Room room, {
    required Future<bool> Function(SeparateShare share) begin,
    void Function(String problem)? onProblem,
  }) async {
    final ask = _askToShare;
    const problem = CallException('Could not share that.');
    if (ask == null || _keys == null) throw problem;
    final SharePart part;
    try {
      part = await SharePart.start(_sharePart!);
    } on ProcessException {
      throw problem;
    }
    if (_room != room || _separateShare != null) {
      await part.stop();
      return false;
    }
    late final SeparateShare share;
    share = _separateShare = SeparateShare(
      name: shareConnectionOf(_me),
      part: part,
      askForPlace: () => ask(withSound: share.isStream),
      onChanged: () {
        if (_room != room) return;
        _limitSeparateShare();
        _refresh();
      },
      canZoom: canZoom,
      onProblem: onProblem,
    );
    unawaited(
      share.ended.then((why) {
        if (_separateShare != share) return;
        _endShareSound();
        _separateShare = null;
        // [startStream] tells it to whoever still waits.
        final isWaiting = share.isStream && share.height == null;
        if (!isWaiting) _shareNotice = why ?? _shareNotice;
        final own = _ownShare;
        _ownShare = null;
        own?.keys.stop();
        _refresh();
      }),
    );
    final hasChosen = await begin(share);
    if (!hasChosen || _separateShare != share) return false;
    try {
      await _shareWithKeys(
        _PartPicture(share),
        isOver: () => _separateShare != share,
        isWithSound: share.isStream,
      );
      return _separateShare == share;
    } on StateError {
      unawaited(share.stop());
      throw problem;
    }
  }

  /// The most lines that the person wants of a picture of this size.
  int? _shareLines(PictureSize? source) =>
      linesWithin(width: _shareWidth, height: _shareHeight, source: source);

  /// What a separate share would use if the voice needed nothing.
  ShareEncoding _wantedFor(SeparateShare share) => _shareLimits.apply(
    frameRate: _shareFrameRate,
    sourceHeight: share.height,
    height: _shareLines(share.size),
    mostKbps: _shareKbps,
    format: share.sentAs,
  );

  PartLimits _partLimits(SeparateShare share) {
    if (share.isStream) return _streamLimits;
    final all = _wantedFor(share);
    final heights = [?_shareLines(share.size), ?_shareLimits.maxHeight];
    return PartLimits.within(
      frameRate: all.frameRate,
      height: heights.isEmpty ? null : heights.reduce(min),
      kbps: _allowance.apply(all.bitrate ~/ 1000),
      // Once the voice has suffered, the second size is the first thing to go.
      hasLight: !_allowance.isCareful,
    );
  }

  /// A stream that has more than this ends, so it is only what the server says.
  PartLimits get _streamLimits => PartLimits.within(
    frameRate: _shareLimits.maxFrameRate ?? 1000,
    height: _shareLimits.maxHeight,
    kbps: _shareLimits.maxKbps ?? 1000000,
  );

  void _limitSeparateShare() {
    final share = _separateShare;
    if (share != null && share.height != null) share.limit(_partLimits(share));
  }

  @override
  Future<void> stopShare() async {
    if (_separateShare case final share?) {
      _endShareSound();
      _ownShare?.keys.stop();
      await share.stop();
      return;
    }
    await _endShare(null);
  }

  @override
  Future<void> limitShare(ShareLimits limits) async {
    _shareLimits = limits;
    _limitSeparateShare();
    await _applyShareLimits();
  }

  /// Runs every few seconds too, because a shared window can change size.
  Future<void> _applyShareLimits() async {
    final share = _share;
    final sender = share?.sender;
    if (share == null || sender == null) return;
    final sent = await _report(share, 'outbound-rtp');
    final sentSize = sentSizeIn(sent);
    final frames = sent?['framesEncoded'] as num? ?? 0;
    // Just after a change, the report is still about frames from before it.
    if (sentSize != null && frames >= _shareSettledAt) {
      _shareSource = captured(
        sentSize,
        _shareEncoding?.shrinkBy ?? 1,
        _shareSource,
      );
    }
    final source = switch (_shareSource) {
      final size? when shareSupport.isPhone => sideways(size),
      final size => size,
    };
    final wanted = _shareLimits.apply(
      frameRate: _shareFrameRate,
      sourceHeight: source?.height,
      height: _shareLines(source),
      mostKbps: _shareKbps,
    );
    if (wanted == _shareEncoding) return;
    // Name only what changes. The library refuses a change to anything else.
    var isDone = false;
    try {
      isDone = await sender.setParameters(
        rtc.RTCRtpParameters(
          encodings: [
            rtc.RTCRtpEncoding(
              maxFramerate: wanted.frameRate,
              maxBitrate: wanted.bitrate,
              scaleResolutionDownBy: wanted.shrinkBy,
            ),
          ],
        ),
      );
    } catch (_) {
      // The connection is being rebuilt. The next check tries again.
    }
    if (!isDone) return;
    _shareEncoding = wanted;
    _shareSettledAt = frames + 10;
  }

  String? get _shareSid => _room?.localParticipant?.trackPublications.values
      .where((publication) => publication.track == _share)
      .firstOrNull
      ?.sid;

  // Whispers

  @override
  Future<void> setWhisperTargets(List<WhisperTarget> targets) async {
    _whisperTargets = List.unmodifiable(targets);
    if (_whispers != null) _keys?.whispers.setTargets(_whisperTargets);
  }

  @override
  Future<void> startWhisper(String keyId) async {
    _whisperEnds?.cancel();
    _whisperEnds = null;
    _whisperKey = keyId;
    _isWhisperKeyLost = false;
    _refresh();
    if (_whispers != null) _keys?.whispers.pressed(keyId);
  }

  @override
  Future<void> stopWhisper() async {
    if (_whisperKey == null) return;
    _whisperKey = null;
    _isWhisperKeyLost = false;
    _whisperEnds = Timer(_whisperTail, () {
      _whisperEnds = null;
      _refresh();
    });
    _refresh();
  }

  @override
  Future<void> loseWhisperKey() async {
    if (_whisperKey == null) return;
    _isWhisperKeyLost = true;
    _refresh();
  }

  @override
  Future<void> answerWhisper(
    WhisperDevice device, {
    required bool mayListen,
  }) async => _keys?.whispers.answer(device, mayListen: mayListen);

  @override
  Future<void> askAboutWhispersAgain() async => _keys?.whispers.askAgain();

  @override
  Future<void> setWhisperVolume(double volume) async {
    _whisperVolume = volume;
    await _applyVolumes();
  }

  Future<GatedMicrophone> _openForWhisper(bool Function() isAllowed) async {
    final track = await openMicrophone(
      isAllowed,
      builtInNoiseRemoval: noiseRemoval.isBuiltIn,
    );
    // Opening one makes the library go back to the first device.
    final device = _microphoneInUse ?? await systemMicrophone.toOpen();
    if (device != null) {
      try {
        await useMicrophone(device);
      } catch (_) {
        await track.stop();
        rethrow;
      }
      track.deviceId = device.id;
    }
    return track;
  }

  void _onWhispersChanged() {
    // Close what must not go on before anything else happens.
    _refresh();
    final whispers = _keys?.whispers;
    final encryption = _encryption;
    final room = _room;
    if (whispers == null || encryption == null || room == null) return;
    _whispers?.update();
    final heard = {for (final one in whispers.heard) one.keyName: one};
    for (final name in encryption.received.where(Whisper.isName).toList()) {
      if (heard.remove(name) == null) encryption.stopReceiving(name);
    }
    for (final MapEntry(key: name, value: whisper) in heard.entries) {
      whisper.giveKeysTo(
        encryption.receiveWith(
          name,
          sender: whisper.speaker,
          source: TrackSource.microphone,
        ),
      );
    }
    // Their tracks can be there already.
    if (heard.isNotEmpty) _receiveAll(room);
    _refresh();
  }

  CallWhispers _describeWhispers() {
    final whispers = _keys?.whispers;
    if (whispers == null) return const CallWhispers();
    return CallWhispers(
      heldKey: _whisperKey,
      isLost: _isWhisperKeyLost,
      sent: [
        for (final plan in whispers.plans)
          WhisperTo(
            target: plan.target,
            isReady: _whispers?.isReady(plan.whisper) ?? false,
            isOpen: _whispers?.isOpen(plan.whisper) ?? false,
            isPaused: plan.whisper?.isPaused ?? false,
            listeners: plan.whisper?.listeners ?? const [],
            asking: plan.asking,
            impostors: plan.impostors,
            notAvailable: plan.notAvailable,
            problem: plan.problem,
            code: _codeOf(plan.whisper),
          ),
      ],
      toMe: [
        for (final whisper in whispers.heard)
          WhisperToMe(
            speaker: whisper.speaker,
            isKnown: whisper.isSpeakerKnown,
            isTalking: _isWhispering(whisper),
            others: whisper.others,
            code: _codeOf(whisper) ?? '',
          ),
      ],
    );
  }

  static String? _codeOf(Whisper? whisper) => switch (whisper?.code) {
    null || [] => null,
    final code => code.map((part) => '$part'.padLeft(5, '0')).join(' '),
  };

  bool _isWhispering(HeardWhisper whisper) =>
      _room?.remoteParticipants.values
          .expand((person) => person.audioTrackPublications)
          .any(
            (publication) =>
                _encryption?.ownerOf(publication) == whisper.keyName &&
                _isOpen(publication) &&
                _talking.isTalking(publication.track?.mediaStreamTrack.id),
          ) ??
      false;

  // Devices

  @override
  Future<List<AudioDevice>> microphones() => systemMicrophone.list();

  @override
  Future<List<AudioDevice>> speakers() async => [
    for (final device in await Hardware.instance.enumerateDevices(
      type: 'audiooutput',
    ))
      AudioDevice(id: device.deviceId, name: device.label),
  ];

  @override
  Future<void> useMicrophone(AudioDevice device) async {
    // Nobody chose this one for what opens by itself.
    _way?.mayOpen = false;
    final microphone = _microphone;
    await _useDevice(() => rtc.Helper.selectAudioInput(device.id));
    for (final track in [
      ?microphone,
      ?viewerVoice.microphone,
      ...?_whispers?.tracks,
    ]) {
      track.deviceId = device.id;
    }
    _microphoneInUse = device;
    _trouble.startOver();
  }

  @override
  Future<void> useSpeaker(AudioDevice device) =>
      _useDevice(() => rtc.Helper.selectAudioOutput(device.id));

  @override
  bool get canSplitSpeakers => Platform.isLinux || Platform.isWindows;

  @override
  Future<void> useStreamSpeaker(AudioDevice? device) =>
      StreamSpeaker.shared.use(device);

  @override
  Future<StreamSpeakerState> lookAtStreamSpeaker() =>
      StreamSpeaker.shared.look();

  Future<void> _useDevice(Future<void> Function() select) async {
    try {
      // Just after a switch, the library sometimes can't find a device it lists.
      await retryBriefly(select);
    } catch (_) {
      throw const CallException('Could not switch to that device.');
    }
  }

  @override
  String? personCode(CallPerson person) => _keys?.personCode(person.id);

  @override
  Future<void> setVolume(CallPerson person, double volume) async {
    _volumes[person.id] = volume;
    await _applyVolumes();
    _refresh();
  }

  @override
  Future<void> setPrioritySpeakers(
    Set<String> userIds, {
    required double others,
  }) async {
    _prioritySpeakers = userIds;
    _priority.others = others;
    await _applyVolumes();
    _movePriority();
    _refresh();
  }

  @override
  void setEvenVoices(bool isOn) {
    if (isOn == _even.isOn) return;
    _even.isOn = isOn;
    unawaited(_applyVolumes());
  }

  bool _followsVoices = false;

  @override
  void setFollowsVoices(bool isOn) => _followsVoices = isOn;

  @override
  void setMicrophoneAlerts(bool isOn) {
    if (isOn == _trouble.isOn) return;
    _trouble.isOn = isOn;
    _refresh();
  }

  @override
  void closeMicrophoneTrouble() {
    _trouble.close();
    _refresh();
  }

  bool _isPriority(String id) =>
      _prioritySpeakers.contains(id.split(':').first);

  /// Whether a priority speaker's voice is played now. It is measured in the sound that
  /// their keys decrypted, so the media server can't pretend it.
  bool get _isPriorityHeard =>
      !_isDeafened &&
      (_room?.remoteParticipants.values.any(
            (person) => person.audioTrackPublications.any((publication) {
              final owner = _ownerOf(person, publication);
              return _isPriority(owner) &&
                  !_isSoundboard(publication) &&
                  _volumes[owner] != 0 &&
                  _isOpen(publication) &&
                  _talking.isTalking(publication.track?.mediaStreamTrack.id);
            }),
          ) ??
          false);

  /// Brings the others to where they have to be in small steps, or it would click.
  void _movePriority() {
    if (_room == null || !_priority.isMoving || _priorityMoves != null) return;
    _priorityMoves = Timer.periodic(PriorityVolume.stepTime, (timer) {
      _priority.step();
      if (!_priority.isMoving) {
        timer.cancel();
        _priorityMoves = null;
      }
      unawaited(_applyVolumes());
    });
  }

  /// How loud a track has to be. [others] is what the priority speakers leave of the
  /// others. Whispers have nothing to do with them, or with even voices.
  double _volumeOf(
    RemoteParticipant person,
    TrackPublication publication, {
    required double others,
  }) {
    final speaker = _speakerOf(person, publication);
    final chosen = _volumes[speaker] ?? 1;
    if (_isSoundboard(publication)) {
      // A typed line is what they say, so it is as loud as they are. Their app says which it
      // is, and it could not get louder this way than their voice.
      return SoundSender.isLine(publication)
          ? chosen * others
          : chosen * others * _soundboardVolume;
    }
    if (_isWhisper(publication)) return chosen * _whisperVolume;
    final voice = _sound.isForMusic ? chosen : chosen * _even.of(speaker);
    return _isPriority(speaker) ? voice : voice * others;
  }

  /// This never opens a closed track. The library keeps those silent whatever
  /// their volume.
  Future<void> _applyVolumes() async {
    final changes = <Future<void>>[];
    final tracks = <String>{};
    for (final person
        in _room?.remoteParticipants.values ?? const <RemoteParticipant>[]) {
      for (final publication in person.audioTrackPublications) {
        final track = publication.track?.mediaStreamTrack;
        final id = track?.id;
        if (track == null || id == null) continue;
        tracks.add(id);
        final volume = _volumeOf(person, publication, others: _priority.now);
        final isSoundboard = _isSoundboard(publication);
        // A new voice is as loud as it is. A new soundboard can have another speaker.
        if (volume == (_played[id] ?? (isSoundboard ? null : 1))) continue;
        _played[id] = volume;
        changes.add(_play(track, id, volume, isSoundboard: isSoundboard));
      }
    }
    for (final id in _played.keys.toList()) {
      if (tracks.contains(id)) continue;
      _played.remove(id);
      StreamSpeaker.shared.forget(id).ignore();
    }
    _applyPlaces();
    _record();
    await changes.wait;
  }

  @override
  bool get canPlacePeople => PlacedTracks.isSupported;

  @override
  bool preparesPlaces = false;

  @override
  Future<void> setPlaces(Map<String, double>? places) async {
    final wasOff = _places == null;
    _places = places;
    _applyPlaces();
    if (wasOff && places != null && _room != null) await lookAtPlaces();
  }

  @override
  ValueListenable<PlacingProblem?> get placingProblem => _placed.problem;

  @override
  Future<void> lookAtPlaces() async {
    await _placed.look();
    _applyPlaces();
  }

  /// Only voices have a place, whispers too. Sounds stay in the middle.
  void _applyPlaces() => _placed.place({
    for (final person
        in _room?.remoteParticipants.values ?? const <RemoteParticipant>[])
      for (final publication in person.audioTrackPublications)
        if (!_isSoundboard(publication) && !_isShareSound(publication))
          ?publication.track?.mediaStreamTrack.id:
              _places?[_speakerOf(person, publication).split(':').first],
  });

  Future<void> _play(
    rtc.MediaStreamTrack track,
    String id,
    double volume, {
    required bool isSoundboard,
  }) async {
    try {
      await (isSoundboard
          ? StreamSpeaker.shared.play(track, volume)
          : rtc.Helper.setVolume(volume, track));
    } catch (_) {
      // The track is gone, or it is too new. The next look tries again.
      if (_played[id] == volume) _played.remove(id);
    }
  }

  // Measuring

  /// Has the shares of other channels make room when we stop hearing people well.
  Future<void> _lookAtVoice() async {
    final room = _room;
    if (room == null || _keys == null) return;
    var (received, lost) = (0, 0);
    double? seconds;
    try {
      for (final report in await reportsOf(room)) {
        final values = report.values;
        if (report.type == 'candidate-pair') {
          final time = values['currentRoundTripTime'] as num?;
          if (time != null) seconds = max(seconds ?? 0, time.toDouble());
        } else if (report.type == 'inbound-rtp' && values['kind'] == 'audio') {
          received += (values['packetsReceived'] as num? ?? 0).toInt();
          lost += (values['packetsLost'] as num? ?? 0).toInt();
        }
      }
    } catch (_) {
      return; // The connection is being rebuilt.
    }
    if (_room != room) return;
    final delay = seconds == null
        ? null
        : Duration(microseconds: (seconds * 1000000).round());
    // Shared screens wait only when no camera is left to make room.
    if (cameras.lookAtVoice(delay: delay, received: received, lost: lost)) {
      return;
    }
    watching.lookAtVoice(
      now: _clock.elapsed,
      delay: delay,
      received: received,
      lost: lost,
    );
  }

  Future<void> _measureDelay() async {
    final pair = await _report(_microphone, 'candidate-pair');
    final seconds = pair?['currentRoundTripTime'] as num?;
    if (seconds == null) return;
    final delay = Duration(microseconds: (seconds * 1000000).round());
    final loss = await _voiceLost();
    streaming.lookAtVoice(delay: delay, loss: loss);
    if (_separateShare case final share?) {
      if (share.isStream) return _lookAtStream(share, delay);
      final wanted = _wantedFor(share);
      _allowance.look(delay: delay, loss: loss, wanted: wanted.bitrate ~/ 1000);
      _limitSeparateShare();
    } else {
      _allowance.rest(delay: delay, loss: loss);
      await _lookAtStream(null, delay);
    }
    _refresh();
  }

  /// Pauses the picture of a stream while our voice suffers.
  Future<void> _lookAtStream(SeparateShare? share, Duration delay) async {
    final sent = await _report(_microphone, 'outbound-rtp');
    final heard = await _report(_microphone, 'remote-inbound-rtp');
    final lost = (heard?['packetsLost'] as num? ?? 0).toInt();
    final hadPaused = _streamPauses.paused > 0;
    _streamPauses.look(
      now: _clock.elapsed,
      delay: delay,
      received: (sent?['packetsSent'] as num? ?? 0).toInt() - lost,
      lost: lost,
      pictures: share?.height == null ? 0 : 1,
    );
    if (share == null || _separateShare != share) return;
    final isPaused = _streamPauses.paused > 0;
    share.hold(isHeld: isPaused);
    if (isPaused && !hadPaused) {
      _shareNotice =
          'Your stream paused, because your voice did not get through well. If '
          'this happens often, lower the bitrate in OBS.';
    }
    _refresh();
  }

  /// How much of our voice got lost lately, from 0 to 1, as the server sees it.
  Future<double> _voiceLost() async {
    final report = await _report(_microphone, 'remote-inbound-rtp');
    final count = report?['roundTripTimeMeasurements'] as num? ?? 0;
    // While we are muted, the last report stays.
    final isNew = count != _voiceReports;
    _voiceReports = count;
    return isNew ? (report?['fractionLost'] as num? ?? 0).toDouble() : 0;
  }

  /// While [_mayLookLess], only one look in this many asks the media library, every 2
  /// seconds. That is work for the whole phone.
  static const _restingLooks = 13;

  bool get _mayLookLess => mayLookLess(
    isOffScreen: _isOffScreen,
    followsVoices: _followsVoices,
    hasEvenVoices: _even.isOn,
    hasOpenMicrophone: _openMicrophone != null,
    isPlayingSound: _sounds?.position != null,
    hearsWhisper: _keys?.whispers.heard.isNotEmpty ?? false,
    hasPrioritySpeaker: () =>
        _room?.remoteParticipants.values.any(
          (person) => person.audioTrackPublications.any(
            (publication) => _isPriority(_ownerOf(person, publication)),
          ),
        ) ??
        false,
  );

  Future<void> _lookWhoIsTalking() async {
    final room = _room;
    if (room == null) return;
    // Without news, the others come back after a moment.
    if (_isLooking) return _followPriority(isHeard: false);
    _isLooking = true;
    var isHeard = false;
    try {
      final microphone = _openMicrophone;
      final reports = await reportsOf(room);
      if (_room != room) return;
      _measure(room, reports);
      final volumes = {
        for (final person in room.remoteParticipants.values)
          for (final publication in person.audioTrackPublications)
            if (!_isShareSound(publication))
              publication.track?.mediaStreamTrack.id: _isDeafened
                  ? 0.0
                  // The level that the library reports is a moment old.
                  : _volumeOf(person, publication, others: _priority.recent) *
                        _placed.louder(publication.track?.mediaStreamTrack.id),
      };
      final isChanged = _talking.hear(
        reports,
        volumeOf: (track) => volumes[track] ?? 1,
        received: volumes.keys,
        // A whisper must not look like talking in the call, also not when it just ended.
        closed: [if (!_mayTalk) _microphone?.mediaStreamTrack.id],
      );
      final isPlaying = _sounds?.position != null;
      _lookAtLoudness(room, reports, volumes);
      final trouble = _trouble.found;
      // It may have closed while the library measured.
      final isStillOpen = microphone == _openMicrophone;
      _trouble.look(reports, open: isStillOpen ? microphone : null);
      if (isChanged ||
          isPlaying != _wasPlayingSound ||
          trouble != _trouble.found) {
        _refresh();
      }
      _wasPlayingSound = isPlaying;
      isHeard = _isPriorityHeard;
    } catch (_) {
      // The connection is being rebuilt. The next look tries again.
    } finally {
      _isLooking = false;
    }
    if (_room == room) _followPriority(isHeard: isHeard);
  }

  /// Our microphone while the call hears it.
  OpenMicrophone? get _openMicrophone => switch (_microphone) {
    final track? when _mayTalk && _isSending(track) =>
      switch (track.mediaStreamTrack) {
        rtc.MediaStreamTrack(enabled: true, :final id?) => (
          track: id,
          closings: MicrophoneUse.shared.closings,
        ),
        _ => null,
      },
    _ => null,
  };

  /// [volumes] is how loud each track was played while the library measured it.
  void _lookAtLoudness(
    Room room,
    List<rtc.StatsReport> reports,
    Map<String?, double> volumes,
  ) {
    if (!_even.isOn || _sound.isForMusic || _isDeafened) return;
    _even.look(reports, {
      for (final person in room.remoteParticipants.values)
        for (final publication in person.audioTrackPublications)
          if (!_isShareSound(publication) &&
              !_isSoundboard(publication) &&
              !_isWhisper(publication) &&
              _isOpen(publication))
            ?publication.track?.mediaStreamTrack.id: (
              person: _speakerOf(person, publication),
              volume: volumes[publication.track?.mediaStreamTrack.id] ?? 1,
              isTalking: _talking.isTalking(
                publication.track?.mediaStreamTrack.id,
              ),
            ),
    });
  }

  void _followPriority({required bool isHeard}) {
    final wasOn = _priority.isOn;
    _priority.look(isHeard: isHeard);
    if (_priority.isOn != wasOn) _refresh();
    _movePriority();
    // Also for a track whose keys have only just said whose it is.
    unawaited(_applyVolumes());
  }

  void _measure(Room room, List<rtc.StatsReport> reports) {
    final now = _clock.elapsed;
    if (state.value.phase != CallPhase.inCall ||
        now - _measuredAt < const Duration(seconds: 1)) {
      return;
    }
    _measuredAt = now;
    connection.value = _meter.read(
      reports,
      now,
      notVoice: {
        for (final person in <Participant>[
          ?room.localParticipant,
          ...room.remoteParticipants.values,
        ])
          for (final publication in person.audioTrackPublications)
            if (_isShareSound(publication))
              ?publication.track?.mediaStreamTrack.id,
      },
    );
  }

  /// Old numbers say nothing about the connection that comes next.
  void _forgetConnection() {
    _meter = CallMeter();
    connection.value = null;
  }

  /// One of the media library's reports about a track that we send.
  /// Null while the connection is being rebuilt, because the library throws then.
  Future<Map<dynamic, dynamic>?> _report(LocalTrack? track, String type) async {
    try {
      final reports = await track?.sender?.getStats() ?? const [];
      return reports.where((report) => report.type == type).firstOrNull?.values;
    } catch (_) {
      return null;
    }
  }

  // What the app shows

  @override
  Widget pictureOf(CallShare share) {
    if (share.isMine) {
      final isStream = _separateShare?.isStream ?? false;
      return Center(
        child: Text(
          isStream
              ? 'You are streaming from OBS'
              : 'You are sharing your screen',
        ),
      );
    }
    final publication = _incoming(share);
    final track = publication?.track;
    if (publication == null || track == null || !_isOpen(publication)) {
      return const SizedBox.shrink();
    }
    return wholePicture(track);
  }

  @override
  Widget? get preview => switch ((_separateShare, _share)) {
    (final share?, _) => share.preview,
    (_, final track?) => previewOfScreen(track, shareSupport),
    _ => null,
  };

  RemoteTrackPublication<RemoteVideoTrack>? _incoming(CallShare share) => _room
      ?.remoteParticipants
      .values
      .expand((person) => person.videoTrackPublications)
      .where((publication) => publication.sid == share.id)
      .firstOrNull;

  @override
  Stream<StreamDetails?>? detailsOf(CallShare share) {
    // A program of its own sends it, and does not say how that goes.
    if (share.isMine && _separateShare != null) return null;
    return measureStream(
      isMine: share.isMine,
      reports: () async =>
          await (share.isMine
              ? _share?.sender?.getStats()
              : _incoming(share)?.track?.receiver?.getStats()) ??
          const [],
    );
  }

  Iterable<TrackPublication> _publications(Room room) => [
    ...?room.localParticipant?.trackPublications.values,
    for (final person in room.remoteParticipants.values)
      ...person.trackPublications.values,
  ];

  /// Whether encryption works on one of our own tracks.
  bool _isSending(LocalTrack? track) =>
      _room?.localParticipant?.trackPublications.values.any(
        (publication) => publication.track == track && _isOpen(publication),
      ) ??
      false;

  bool _isOpen(TrackPublication publication) =>
      _encryption?.isWorkingOn(publication) ?? false;

  /// Opens or closes every track as [CallEncryption] says, then updates [state].
  void _refresh([CallPhase? connection]) {
    if (connection != null) _connection = connection;
    // The person can have muted or unmuted themselves.
    _level.follow();
    // Before anything that viewers or the call can hear opens.
    _whispers?.silence();
    viewerVoice.check();
    cameras.refresh();
    final room = _room;
    if (room == null) return;
    if (_separateShare case final share?) {
      watching.dotArea = share.area;
      _restPointing();
    }
    // Opening or closing the microphone can change it.
    if (_sound.isForMusic) unawaited(_applyBitrate());
    final keys = _keys;
    final people = <Participant>[
      ?room.localParticipant,
      ...room.remoteParticipants.values.where(_isPerson),
    ];
    final opening = <void Function()>[];
    for (final publication in _publications(room)) {
      final track = publication.track;
      // [_shareSound], [_received] and [_whispers] open those.
      if (_isShareSound(publication)) continue;
      if (track is GatedMicrophone &&
          (_whispers?.tracks.contains(track) ?? false)) {
        continue;
      }
      // The soundboard opens its own track.
      if (track is GatedSound) continue;
      final isWanted = switch (track) {
        // Never one that is on its way out, or that nothing here knows about.
        GatedMicrophone() => track == _microphone && _mayTalk,
        GatedScreen() => track == _share && _maySendShare,
        GatedCamera() => cameras.mayOpen(publication),
        LocalTrack() => true,
        RemoteAudioTrack() => !_hearsNobody,
        RemoteVideoTrack() when isCamera(publication) => cameras.mayOpen(
          publication,
        ),
        _ => true,
      };
      final isOpen = _isOpen(publication) && isWanted;
      switch (track?.mediaStreamTrack) {
        case final IncomingTrack incoming:
          incoming.isOpen = isOpen;
        case final outgoing? when isOpen:
          opening.add(() => outgoing.enabled = true);
        case final outgoing:
          outgoing?.enabled = false;
      }
    }
    // Everything else is closed by now, so the microphone and a whisper are never open
    // together.
    for (final open in opening) {
      open();
    }
    _whispers?.open();
    _sounds?.check();
    _record();
    _shareSound?.check();
    // After the picture has stopped, because its viewers hear of it.
    _share?.isPaused = _isSharePaused;
    final hasKeys = _encryption?.hasKeys ?? false;
    if (_hasLeft &&
        _connection == CallPhase.inCall &&
        !(_encryption?.isHeld ?? false)) {
      _move?.cancel();
      _move = null;
    }
    final isMoving = _move != null && hasKeys;
    final phase = isMoving
        ? CallPhase.inCall
        : _connection == CallPhase.inCall && !(_encryption?.maySend ?? false)
        ? CallPhase.reconnecting
        : _connection;
    final inCall = peopleInCall(
      me: _me,
      senders: people.map(_describe),
      withKeys: keys?.people ?? const [],
      deviceKeys: keys?.deviceKeys ?? const {},
      nameOf: keys?.channel.nameOf,
      volumes: _volumes,
      isMuted: _isMuted,
    );
    final isStreaming = switch (_separateShare) {
      final share? => share.isStream && share.height != null,
      null => false,
    };
    final ownShare = switch ((_separateShare, _share)) {
      (final share?, _) => (share.height != null, share.isEncrypted),
      (_, final share?) => (true, _isSending(share)),
      _ => (false, false),
    };
    final shares = [
      // Also while it has no publication, because the next keys bring it back.
      if (ownShare.$1)
        CallShare(
          id: shareConnectionOf(_me),
          name: keys?.channel.nameOf(_me.split(':').first) ?? _me,
          isMine: true,
          isEncrypted: _isShareReady(ownShare.$2),
        ),
      for (final person in people)
        for (final publication in person.videoTrackPublications)
          if (publication.source == TrackSource.screenShareVideo &&
              keys == null &&
              person is! LocalParticipant)
            CallShare(
              id: publication.sid,
              name: _nameOf(_ownerOf(person, publication), person),
              isMine: false,
              isEncrypted: _isOpen(publication),
            ),
    ];
    final overdue = _overdue.update([
      // Without a connection, everything is closed for another reason.
      if (phase == CallPhase.inCall && !isMoving) ...[
        for (final person in inCall)
          if (!person.isMuted &&
              !person.isEncrypted &&
              // Without sound there is nothing to check.
              !person.isSilent &&
              // Without a microphone there is nothing to check.
              (!person.isMe || _microphone != null))
            person.id,
        // A separate share is not here. It ends by itself if something is wrong, and
        // says why.
        for (final share in shares)
          if (!share.isEncrypted && !(share.isMine && _separateShare != null))
            share.id,
      ],
    ], _clock.elapsed);
    if (phase != CallPhase.inCall) _forgetConnection();
    state.value = CallState(
      phase: phase,
      isMuted: _isMuted,
      isDeafened: _isDeafened,
      // The server takes it away for the check too, which is no moderator's doing.
      maySpeak: _maySpeak || _pause != null,
      isChecking: _pause != null,
      opensAfterCheck: _pause?.opens ?? false,
      microphoneProblem: _problem,
      microphoneTrouble: _trouble.found,
      isMicrophoneOpen: _mayTalk && _isSending(_microphone),
      isForMusic: _sound.isForMusic,
      code: keys?.code,
      whispers: _describeWhispers(),
      isPriorityHeard: _priority.isOn,
      recordings: keys?.recordings.signs ?? const [],
      ownRecording: switch (_recordingPath) {
        null => null,
        final path => OwnRecording(
          path: path,
          hasBegun: _isRecording,
          missing: {
            for (final id in keys?.people ?? const <String>[])
              if (id != _me && !(keys?.recordings.seen.contains(id) ?? false))
                id,
          },
        ),
      },
      lastRecording: _lastRecording,
      notPrivate: switch (keys) {
        null => NotPrivate.typedKey,
        _ when keys.phase == KeyPhase.ready => null,
        _ => NotPrivate.agreeing,
      },
      people: inCall,
      shares: shares,
      overdue: overdue,
      gone: _leavers.gone,
      shareNotice: _shareNotice,
      isMoving: isMoving,
      isSharingSound: _shareSound != null || _maySendShareSound && isStreaming,
      isStreaming: isStreaming,
      shareEncoder: _shareEncoder,
      shareFormat: _separateShare?.format,
      covering: _covering,
      zooming: _separateShare?.zooming ?? Zooming.impossible,
      framing: _separateShare?.framing ?? Framing.whole,
      check: _separateShare?.check ?? ScreenCheck.none,
      heardByViewers: {
        for (final person in room.remoteParticipants.values)
          ?speakerToViewers(person.identity),
      },
      phone: _phone,
    );
    if (keys != null) {
      // Deafening closes the sound of shares too.
      _received?.show();
      watching.pictureChanged();
    }
  }

  /// Whether what we share is encrypted. Without viewers nothing is sent, so there is
  /// nothing to check yet.
  bool _isShareReady(bool isEncrypted) =>
      isEncrypted ||
      (_encryption?.hasKeys ?? false) &&
          (_ownShare?.keys.group != null) &&
          _ownShare!.keys.viewers.isEmpty;

  Sender _describe(Participant person) => Sender(
    identity: person.identity,
    name: person.name,
    isMe: person is LocalParticipant,
    isMuted:
        person.audioTrackPublications
            .where(
              (publication) =>
                  !_isWhisper(publication) &&
                  !_isSoundboard(publication) &&
                  !_isShareSound(publication),
            )
            .firstOrNull
            ?.muted ??
        true,
    tracks: [
      for (final publication in person.trackPublications.values)
        // The app shows whispers apart from the call.
        if (!_isWhisper(publication) && !_isShareSound(publication))
          (
            owner: _ownerOf(person, publication),
            isAudio: publication.kind == TrackType.AUDIO,
            isSoundboard: _isSoundboard(publication),
            isLine: person is LocalParticipant
                ? _sounds?.use == SentSound.line
                : SoundSender.isLine(publication),
            isOpen: _isOpen(publication),
            // The library measures our own microphone before it is muted.
            isTalking: person is LocalParticipant && _isSoundboard(publication)
                ? _sounds?.position != null
                : (publication.track != _microphone || _mayTalk) &&
                      _talking.isTalking(
                        publication.track?.mediaStreamTrack.id,
                      ),
            isSilent: _talking.isSilent(publication.track?.mediaStreamTrack.id),
          ),
    ],
  );

  /// Whether a track is a whisper. Its name is only the media server's word, so the keys
  /// that it uses decide once they are known.
  bool _isWhisper(TrackPublication publication) =>
      Whisper.isName(_encryption?.ownerOf(publication) ?? publication.name);

  /// Whether a connection is someone in the call. The other ones only send something,
  /// such as a whisper from another channel. Someone with the keys always counts, because
  /// they can listen, whatever the media server says about them.
  bool _isPerson(Participant connection) {
    final withKeys = _keys?.people;
    return withKeys == null ||
        withKeys.contains(connection.identity) ||
        (connection.permissions.canSubscribe);
  }

  /// Whether something is the sound of a share, which is nobody's voice. This goes by the
  /// keys that open it, so the media server can't hide a voice this way.
  bool _isShareSound(TrackPublication publication) =>
      publication.track is GatedShareSound ||
      publication is RemoteTrackPublication &&
          isSoundOfShare(_encryption?.ownerOf(publication) ?? publication.name);

  /// Our own name in the call. With real keys, the media server has no say in it.
  String get _me => _keys?.me ?? _room?.localParticipant?.identity ?? '';

  /// Whose keys a track uses. Before it has any, nothing of it is played.
  String _ownerOf(Participant person, TrackPublication publication) =>
      person is LocalParticipant
      ? _me
      : personOfKey(_encryption?.ownerOf(publication) ?? person.identity);

  /// Like [_ownerOf], and for a whisper whoever speaks.
  String _speakerOf(Participant person, TrackPublication publication) {
    final owner = _ownerOf(person, publication);
    return Whisper.isName(owner) ? person.identity : owner;
  }

  String _nameOf(String id, Participant person) =>
      _keys?.channel.nameOf(id.split(':').first) ??
      (person.name.isEmpty ? id : person.name);
}

/// What to tell someone whose share ended. Null if they ended it.
String? whyShareEnded(OwnShareEnd end) => switch (end) {
  OwnShareEnd.stopped || OwnShareEnd.over => null,
  OwnShareEnd.notInCall => 'Your share ended, because you left the call.',
  OwnShareEnd.removed =>
    'Your share ended, because you may not share your screen here.',
  OwnShareEnd.notPrivate =>
    'Your share ended, because the server broke a rule that keeps it private.',
  // Only a terminal ends for want of an answer.
  OwnShareEnd.noAnswer ||
  OwnShareEnd.failed => 'Your share ended, because it could not get its keys.',
};

/// The call, as far as watching needs it.
class _InCall implements CurrentCall {
  _InCall(this._calls, this._keys);

  final LiveKitCallService _calls;
  final CallKeyLink _keys;

  @override
  String get channelId => _keys.channel.channelId;
  @override
  List<int>? get serverKey => _keys.serverKeyOfCall;
  @override
  Map<String, String> get deviceKeys => _keys.deviceKeys;
  @override
  ShareReceiver? get receiver => _calls._received;
}

/// The microphone, as far as the voice for viewers needs it.
class _VoiceForViewers implements VoiceSource {
  _VoiceForViewers(this._calls);

  final LiveKitCallService _calls;

  @override
  String? get callChannelId => _calls._callChannelId;

  @override
  bool get isMicrophoneOpen => _calls._isInCall
      ? _calls._mayTalk && _calls._maySpeak
      : _calls._isMicrophoneOpen;

  @override
  bool get hasBuiltInNoiseRemoval =>
      _calls._microphone?.hasBuiltInNoiseRemoval ??
      _calls.noiseRemoval.isBuiltIn;

  @override
  Future<void> prepareVoice() async {
    final calls = _calls;
    if (!calls._isInCall) {
      // Until the talk key or a voice opens it.
      calls._isMicrophoneOpen = false;
      // What an earlier call used can be gone.
      calls._microphoneInUse = null;
    }
    final problem = await calls._findProblem(calls.microphoneAccess.ask);
    if (problem != null) throw CallException(problem.message);
    // A call has started it already.
    if (calls._microphone == null) calls.noiseRemoval.start();
  }

  @override
  Future<GatedMicrophone> openVoice(bool Function() isAllowed) async {
    final calls = _calls;
    final device =
        calls._microphoneInUse ?? await calls.systemMicrophone.toOpen();
    final microphone = await GatedMicrophone.openForViewers(
      isAllowed,
      builtInNoiseRemoval: hasBuiltInNoiseRemoval,
      deviceId: device?.id,
    );
    // They chose another one meanwhile.
    if (calls._microphoneInUse case final newer? when newer.id != device?.id) {
      await calls.useMicrophone(newer);
    }
    return microphone;
  }

  int _ticks = 0;

  @override
  Future<String?> lookAtVoiceMicrophone() async {
    final calls = _calls;
    // The call looks for itself, and mutes the person.
    if (calls._isInCall) return null;
    await calls._applyNoiseRemoval();
    // On Windows this opens the device for a moment.
    if (++_ticks % 5 != 0) return null;
    return (await calls._findProblem(calls.microphoneAccess.look))?.message;
  }

  @override
  void voiceChanged() {
    final calls = _calls;
    if (!calls._isInCall && !calls.viewerVoice.isOn) calls.noiseRemoval.stop();
    calls._level.follow();
  }
}

/// The microphone, as far as a check for bad sound needs it.
class _MicrophoneForCheck implements CheckMicrophone {
  _MicrophoneForCheck(this._calls);

  final LiveKitCallService _calls;

  @override
  int get kbps => _calls._sound.kbps;

  @override
  CallPause? pause({required void Function() onUnmute}) {
    final calls = _calls;
    calls.viewerVoice.turnOff(
      'Viewers can\'t hear you any more, because you checked your sound.',
    );
    if (calls._room == null || calls._openingFor != null) return null;
    final pause = calls._pause = _Pause(
      calls,
      onUnmute,
      opens: !calls._isMuted && !calls._isDeafened,
    );
    // Nothing goes to the call any more when this returns.
    unawaited(calls._dropMicrophone());
    return pause;
  }

  @override
  Future<MicrophoneProblem?> ask() =>
      _calls._findProblem(_calls.microphoneAccess.ask);

  @override
  Future<void> openSettings() => _calls._openMicrophoneSettings();

  @override
  CheckRoom makeRoom() => LiveKitCheckRoom(this);

  @override
  SoundPlayer get player => SoundPlayer.forJoinSounds();

  @override
  Future<GatedMicrophone> open(
    bool Function() isAllowed, {
    required bool isSent,
    AudioDevice? device,
  }) async {
    final calls = _calls;
    calls.noiseRemoval.start();
    final chosen =
        device ??
        calls._microphoneInUse ??
        await calls.systemMicrophone.toOpen();
    if (!isSent) {
      return GatedMicrophone.openForMessage(
        isAllowed,
        builtInNoiseRemoval: calls.noiseRemoval.isBuiltIn,
        deviceId: chosen?.id,
      );
    }
    final microphone = await calls.openMicrophone(
      isAllowed,
      builtInNoiseRemoval: calls.noiseRemoval.isBuiltIn,
    );
    // Opening one makes the library go back to the first device.
    if (chosen != null) {
      try {
        await rtc.Helper.selectAudioInput(chosen.id);
        microphone.deviceId = chosen.id;
      } catch (_) {
        await microphone.stop();
        rethrow;
      }
    }
    return microphone;
  }

  @override
  void closed() {
    final calls = _calls;
    if (!calls._isInCall && !calls.viewerVoice.isOn) calls.noiseRemoval.stop();
  }
}

/// What a phone call has changed so far.
class _Way {
  _Way({
    required this.wasDeafened,
    required this.closedIt,
    required this.mayOpen,
  });

  final bool wasDeafened;

  /// Whether the microphone is closed because of the phone, and for no other reason.
  bool closedIt;

  /// Whether it is certain that nothing else wants it closed, also since then.
  bool mayOpen;
  bool isOver = false;
}

class _Pause implements CallPause {
  _Pause(this._calls, this.onUnmute, {required this.opens});

  final LiveKitCallService _calls;
  final void Function() onUnmute;

  /// Whether the microphone opens when this ends.
  bool opens;

  bool get isQuiet => _isQuiet;
  bool _isQuiet = false;

  @override
  set isQuiet(bool isQuiet) {
    _isQuiet = isQuiet;
    _calls._refresh();
  }

  /// The server looks at who may speak once a second.
  static const _longestWait = Duration(seconds: 5);

  @override
  Future<void> end({required bool opensAgain}) async {
    if (!opensAgain) opens = false;
    _isQuiet = false;
    if (_calls._pause == this) _calls._refresh();
    final waiting = Stopwatch()..start();
    while (_calls._pause == this &&
        opens &&
        !_calls._maySpeak &&
        waiting.elapsed < _longestWait) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    if (_calls._pause != this) return;
    _calls._pause = null;
    if (!opens || !_calls._maySpeak) return _calls._refresh();
    await _calls.setMuted(false);
  }
}

/// A share that the kit captures and sends.
class _KitPicture implements ShareOutput {
  _KitPicture(this._calls, this._room, this._track);

  final LiveKitCallService _calls;
  final Room _room;
  final GatedScreen _track;

  @override
  void use(SentKeys? keys) {
    // Nothing goes out under the old name any more.
    _track.mediaStreamTrack.enabled = false;
    final before = _calls._publishing;
    _calls._publishing = _change(before, keys);
    // Whoever starts a share waits for it, and nobody does later.
    _calls._publishing.ignore();
  }

  Future<void> _change(Future<void> before, SentKeys? keys) async {
    await before;
    bool isOver() => _calls._room != _room || _calls._share != _track;
    if (isOver()) return;
    try {
      if (_calls._shareSid case final sid?) {
        _calls._renamed.add(sid);
        await _track.keepWhile(
          () => _room.localParticipant!.removePublishedTrack(sid),
        );
        _calls._encryption?.forgetTrack(_track);
      }
      if (keys == null || isOver()) return;
      _calls._encryption!.useFor(_track, keys);
      await _calls._publishShare(_room, _track, keys.name);
    } catch (_) {
      if (!isOver()) unawaited(_calls._endShare('Could not share that.'));
      rethrow;
    }
  }
}

/// A share that a program of its own captures and sends.
class _PartPicture implements ShareOutput {
  _PartPicture(this._share);

  final SeparateShare _share;

  @override
  void use(SentKeys? keys) => _share.use(keys?.keys, sound: keys?.sound);
}
