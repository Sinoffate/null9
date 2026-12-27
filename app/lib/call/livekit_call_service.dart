import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:call_recorder/call_recorder.dart';
import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart';
import 'package:soundboard/soundboard.dart';

import 'call_access.dart';
import 'call_encryption.dart';
import 'call_key_link.dart';
import 'call_room.dart';
import 'call_service.dart';
import 'gated_tracks.dart';
import 'incoming_tracks.dart';
import 'join_problem.dart';
import 'key_agreement.dart';
import 'lost_tracks.dart';
import 'microphone_access.dart';
import 'system_microphone.dart';
import 'noise_removal.dart';
import 'overdue.dart';
import 'people_in_call.dart';
import 'retry.dart';
import 'priority_volume.dart';
import 'recorded_tracks.dart';
import 'recording_agreement.dart';
import 'separate_share.dart';
import 'share_allowance.dart';
import 'share_connection.dart';
import 'share_part.dart';
import 'share_support.dart';
import 'sound_sender.dart';
import 'talking.dart';
import 'tolerant_connectivity.dart';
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
    this._sharePart,
    ShareSupport? shareSupport,
    MicrophoneAccess? microphoneAccess,
    SystemMicrophone? systemMicrophone,
  }) : shareSupport =
           shareSupport ??
           ShareSupport.detect(
             operatingSystem: Platform.operatingSystem,
             environment: Platform.environment,
             hasSharePart: _sharePart != null,
           ),
       noiseRemoval = NoiseRemoval(cleaner ?? VoiceCleaner()),
       systemMicrophone = systemMicrophone ?? SystemMicrophone.ofThisSystem() {
    this.microphoneAccess =
        microphoneAccess ?? MicrophoneAccess.ofThisSystem(microphones);
    // The kit's own log can contain server addresses and message details.
    setLoggingLevel(LoggerLevel.kOFF);
    if (Platform.isLinux &&
        ConnectivityPlatform.instance is! TolerantConnectivity) {
      ConnectivityPlatform.instance = TolerantConnectivity(
        ConnectivityPlatform.instance,
      );
    }
  }

  @override
  final ValueNotifier<CallState> state = ValueNotifier(const CallState());

  @override
  final ShareSupport shareSupport;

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
  Timer? _checks;
  Timer? _looks;
  Talking _talking = Talking();
  bool _isLooking = false;
  bool _isMuted = false;
  bool _isDeafened = false;
  bool _wasMutedBeforeDeafened = false;
  bool _isMicrophoneOpen = true;

  MicrophoneProblem? _problem;
  bool _isLookingAtMicrophone = false;
  int _ticks = 0;

  /// Null for the one that the system picks.
  AudioDevice? _microphoneInUse;
  Duration? _delay;
  int _attempt = 0;

  /// Whether a moderator took the microphone away since this person began to join.
  bool _wasDropped = false;
  final _overdue = Overdue();
  final _clock = Stopwatch()..start();
  final _volumes = <String, double>{};

  /// The volume that each track is played at, by the media library's name for it. One that
  /// is not in here is at 1.
  final _played = <String, double>{};

  /// By user id.
  Set<String> _prioritySpeakers = const {};
  final _priority = PriorityVolume();
  Timer? _priorityMoves;
  int _shareFrameRate = 30;
  int? _shareHeight;
  int? _shareKbps;
  int? _shareSourceHeight;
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
  Future<SharePlace?> Function()? _askToShare;
  ShareAllowance _allowance = ShareAllowance();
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
    _showJoining(NotPrivate.agreeing);
    _isMicrophoneOpen = microphoneOpen;
    _microphoneInUse = null;
    _problem = null;
    _delay = null;
    _talking = Talking();
    _allowance = ShareAllowance();
    _shareNotice = null;
    _askToShare = access.askToShare;
    _isLooking = false;
    _lastRecording = null;
    _played.clear();
    _priority.reset();
    _connection = CallPhase.joining;
    _overdue.clear();
    // Leaving can happen during any wait below. Then stop, and close whatever
    // was opened since.
    final attempt = _openingFor = ++_attempt;
    bool isCancelled() => attempt != _attempt;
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
          _end(_stopped, CallTrouble.encryption);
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
        if (keys.recordings.signs.isNotEmpty) _isMuted = true;
        _showJoining(null);
      }

      problem = _notSetUp;
      // The options mark what we send as encrypted. The manager does the work.
      room = _room = callRoom(
        RoomOptions(
          encryption: E2EEOptions(keyProvider: encryption.keyProvider),
        ),
        CallConnections(
          decrypt: encryption.decrypt,
          encrypt: encryption.encrypt,
        ),
      );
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
        problem = joinProblem(error);
        rethrow;
      }
      if (isCancelled()) return await room.disconnect();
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
      _applyShareLimits();
      _applyNoiseRemoval();
      _lookAtMicrophone();
      _lookAtRecording();
      final room = _room;
      if (room != null) _encryption?.checkReadable(_publications(room));
      if (_overdue.isWaiting) _refresh();
    });
    _looks = Timer.periodic(
      const Duration(milliseconds: 150),
      (_) => _lookWhoIsTalking(),
    );
    _sounds = SoundSender(
      room: room,
      mayPublish: () => _maySpeak,
      isSending: _isSending,
      hasBuiltInNoiseRemoval: () => noiseRemoval.isBuiltIn,
      onChanged: () {
        if (_room == room) _refresh();
      },
    );
    _refresh(CallPhase.inCall);
    if (_keys case final keys?) {
      _whispers = WhisperSound(
        agreement: keys.whispers,
        room: room,
        encryption: _encryption!,
        channelId: keys.channelId,
        openMicrophone: _openForWhisper,
        access: keys.channel.whisperAccess,
        mayPublish: () => _maySpeak,
        isHeld: (keyId) => keyId == _whisperKey && !_isWhisperKeyLost,
        onChanged: () {
          if (_room == room) _refresh();
        },
      );
      keys.whispers.setTargets(_whisperTargets);
    }
  }

  @override
  Future<void> leave() => _close(const CallState());

  Future<void> _end(String notice, [CallTrouble? trouble]) async {
    if (_room == null) return;
    await _close(
      CallState(
        notice: notice,
        trouble: trouble,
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
  );

  void _onKeysChanged() {
    final keys = _keys;
    _refresh();
    if (keys == null || _room == null) return;
    if (_keyProblem(keys) case final problem?) {
      unawaited(
        _end(
          problem,
          keys.phase == KeyPhase.notPrivate ? CallTrouble.brokenRule : null,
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
    final attempt = ++_attempt;
    final devices = [_microphone, _share];
    final room = _room;
    final events = _events;
    final encryption = _encryption;
    final keys = _keys;
    // Anything below may take long, or never finish.
    for (final device in devices) {
      device?.mediaStreamTrack.enabled = false;
    }
    final recording = _finishRecording();
    final whispers = _whispers?.close();
    _whispers = null;
    final sounds = _sounds?.close();
    _sounds = null;
    encryption?.stopAttaching();
    _checks?.cancel();
    _looks?.cancel();
    _priorityMoves?.cancel();
    _priorityMoves = null;
    _room = null;
    _events = null;
    _encryption = null;
    _keys = null;
    _microphone = null;
    _stopLevel = null;
    _share = null;
    final separateShare = _separateShare;
    _separateShare = null;
    unawaited(separateShare?.stop());
    keys?.close();
    // Stop these first. The room only knows the ones it already sends.
    for (final device in devices) {
      await _briefly(device?.stop());
    }
    await _briefly(whispers);
    await _briefly(sounds);
    await _briefly(recording);
    // It has a key of this call until then.
    await _briefly(separateShare?.ended);
    // A new call may be using it by now.
    if (attempt == _attempt) noiseRemoval.stop();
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
    // A call that is ending must not change the next one.
    void on<E extends RoomEvent>(void Function(E event) react) =>
        events.on<E>((event) {
          if (_room == room) react(event);
        });
    on<TrackPublishedEvent>((event) => _receive(event.publication));
    on<TrackSubscribedEvent>((event) => _onReceiving(room, event));
    on<TrackUnsubscribedEvent>((_) => _onTracksChanged(room));
    on<LocalTrackPublishedEvent>((event) {
      // A share that is sent again starts at full size.
      if (event.publication.track == _share) {
        _shareEncoding = null;
        _shareSettledAt = 0;
      }
      _onTracksChanged(room);
    });
    on<LocalTrackUnpublishedEvent>((event) {
      _whispers?.lost(event.publication.track);
      _sounds?.lost(event.publication.track);
      if (event.publication.track == _share) _share = null;
      _onTracksChanged(room);
    });
    on<ParticipantConnectedEvent>((_) => _refresh());
    on<ParticipantDisconnectedEvent>((_) => _refresh());
    on<ParticipantNameUpdatedEvent>((_) => _refresh());
    on<ParticipantPermissionsUpdatedEvent>((event) {
      final isOver = event.participant is LocalParticipant && !_maySpeak;
      // The server let go of the microphone already.
      if (isOver) unawaited(_dropMicrophone());
      _whispers?.update();
      _refresh();
    });
    on<TrackMutedEvent>((event) {
      // Whoever runs the call can mute someone too.
      if (event.publication.track == _microphone) _isMuted = true;
      _whispers?.lost(event.publication.track);
      _sounds?.lost(event.publication.track);
      _refresh();
    });
    on<TrackUnmutedEvent>((_) => _refresh());
    on<RoomResumingEvent>((_) => _refresh(CallPhase.reconnecting));
    on<RoomReconnectingEvent>((_) {
      // Every track is sent again on a new connection, so check them again.
      _encryption?.checkEverythingAgain();
      _refresh(CallPhase.reconnecting);
    });
    on<RoomReconnectedEvent>((_) {
      _refresh(CallPhase.inCall);
      _receiveAll(room);
      unawaited(
        recoverLostTracks(
          room,
          isWanted: _isWanted,
          isCurrent: () => _room == room,
        ),
      );
      _onTracksChanged(room);
    });
    on<RoomDisconnectedEvent>(
      (event) => _end(switch (event.reason) {
        DisconnectReason.duplicateIdentity =>
          'You joined this call from somewhere else.',
        DisconnectReason.participantRemoved =>
          'You were removed from the call.',
        DisconnectReason.roomDeleted => 'The call was ended.',
        _ => 'The connection was lost.',
      }),
    );
  }

  /// Any change can make both sides agree on codecs again, so check them.
  void _onTracksChanged(Room room) {
    unawaited(_encryption?.checkCodecsAgain(_publications(room)));
    _refresh();
  }

  // Receiving

  /// The kit announces only what appears while connected, so ask for the rest.
  void _receiveAll(Room room) => room.remoteParticipants.values
      .expand((person) => person.trackPublications.values)
      .forEach(_receive);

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
    if (_isOwnShare(publication.participant)) return;
    if (_isWanted(publication)) unawaited(_subscribe(publication));
    _refresh();
  }

  bool _isWanted(RemoteTrackPublication publication) =>
      !_isOwnShare(publication.participant) &&
      publication.encryptionType != EncryptionType.kNone &&
      (Whisper.isName(publication.name)
          ? publication.source == TrackSource.microphone &&
                (_encryption?.isReceiving(
                      publication.name,
                      sender: publication.participant.identity,
                    ) ??
                    false)
          : publication.source == TrackSource.microphone ||
                publication.source == TrackSource.screenShareVideo);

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
      _listenToLevel();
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

  /// Notices that the person allowed or blocked the microphone, or plugged one in or out.
  Future<void> _lookAtMicrophone() async {
    final room = _room;
    // Unmuting looks for itself.
    if (room == null || _isLookingAtMicrophone || _openingFor != null) return;
    // On Windows this opens the device for a moment, so do it less when all is well.
    if (_problem == null && (_microphone == null || ++_ticks % 5 != 0)) return;
    _isLookingAtMicrophone = true;
    final problem = await _findProblem(microphoneAccess.look);
    _isLookingAtMicrophone = false;
    if (_room != room || _openingFor != null) return;
    await _setProblem(problem);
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
      case null || MicrophoneProblem.missing:
        return;
      case MicrophoneProblem.refused:
        final problem = await _findProblem(microphoneAccess.ask);
        if (_room == room && _openingFor == null) await _setProblem(problem);
      case MicrophoneProblem.blocked:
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
  }

  /// Turns the microphone off after a moderator muted this person, or when the system
  /// takes it away. Only their own unmuting opens one again.
  Future<void> _dropMicrophone() async {
    _isMuted = _wasMutedBeforeDeafened = _wasDropped = true;
    final microphone = _microphone;
    _microphone = null;
    _stopLevel = null;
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

  static bool _isAllowedToSpeak(Participant? person) {
    final may = person?.permissions;
    if (may == null) return true;
    // An empty list stands for every source.
    return may.canPublish &&
        (may.canPublishSources.isEmpty ||
            may.canPublishSources.any((source) => source.name == 'MICROPHONE'));
  }

  Future<void> _send(Room room, GatedMicrophone microphone) =>
      room.localParticipant!.publishAudioTrack(
        microphone,
        publishOptions: const AudioPublishOptions(
          encoding: AudioEncoding(maxBitrate: 96000),
        ),
      );

  @override
  Future<void> setMuted(bool muted) async {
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
  Future<void> setDeafened(bool deafened) async {
    if (deafened == _isDeafened) return;
    if (_room == null && _openingFor != _attempt) return;
    if (deafened) _wasMutedBeforeDeafened = _isMuted;
    _isDeafened = deafened;
    await setMuted(
      deafened ||
          _wasMutedBeforeDeafened ||
          (_microphone?.isMutedByOthers ?? false),
    );
  }

  @override
  Future<void> setMicrophoneOpen(bool open) async {
    _isMicrophoneOpen = open;
    _refresh();
  }

  @override
  Future<void> setNoiseSuppression(NoiseSuppression choice) async {
    noiseRemoval.choice = choice;
    // Someone who is still joining may have started it already.
    if (_room == null) return;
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
    if (microphone == null || _isReopening) return;
    if (microphone.hasBuiltInNoiseRemoval == noiseRemoval.isBuiltIn) return;
    _isReopening = true;
    try {
      await _stopLevel?.call();
      _stopLevel = null;
      await microphone.setBuiltInNoiseRemoval(noiseRemoval.isBuiltIn);
    } catch (_) {
      // The connection is being rebuilt. The next check tries again.
    } finally {
      _isReopening = false;
    }
    if (_microphone != microphone) {
      // The call ended or a moderator muted them meanwhile, so nothing else closes
      // what was just opened.
      await microphone.stop();
      _listenToLevel();
      return;
    }
    _listenToLevel();
    _refresh();
  }

  bool _isReopening = false;

  bool get _mayTalk =>
      !_isMuted &&
      _isMicrophoneOpen &&
      // The whole call would hear what is being whispered.
      _whisperKey == null &&
      _whisperEnds == null;

  @override
  Stream<double> get microphoneLevel => _level.stream;

  late final _level = StreamController<double>.broadcast(
    onListen: _listenToLevel,
    onCancel: () {
      unawaited(_stopLevel?.call());
      _stopLevel = null;
    },
  );
  Future<void> Function()? _stopLevel;

  /// Works out the level only while something uses it.
  void _listenToLevel() {
    // Whoever opens the microphone again calls this when it is open.
    if (!_level.hasListener || _stopLevel != null || _isReopening) return;
    _stopLevel = _microphone?.listenToLevel(_level.add);
  }

  // Sounds

  @override
  bool get canPlaySounds => SoundboardOutput.isSupported;

  @override
  Future<void> playSound(Int16List sound, {double volume = 1}) async {
    final sounds = _sounds;
    if (sounds == null) throw const CallException('You are not in a call.');
    await sounds.play(sound, volume: volume);
  }

  @override
  Future<void> stopSound() async {
    _sounds?.stop();
    _refresh();
  }

  @override
  Duration? get soundPosition => _sounds?.position;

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
      // These are switched off while nobody may hear them.
      for (final publication
          in room.localParticipant?.audioTrackPublications ??
              const <LocalTrackPublication<LocalAudioTrack>>[])
        if (publication.track case final track?
            when track == _microphone || track is GatedSound)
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

  /// Whether a track carries sounds. The media server could say this of any track, so it
  /// only decides how the app shows a track and how loud it is, never whether it is played.
  static bool _isSoundboard(TrackPublication publication) =>
      publication.name == SoundSender.trackName;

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

  @override
  Future<void> startShare(
    ShareSource source, {
    required int frameRate,
    int? height,
    int? maxKbps,
  }) async {
    final room = _room;
    if (room == null || _share != null || _separateShare != null) return;
    _shareFrameRate = frameRate;
    _shareHeight = height;
    _shareKbps = maxKbps;
    _shareSourceHeight = null;
    _shareSettledAt = 0;
    _shareNotice = null;
    if (shareSupport.desktopOffers) return _startSeparateShare(room);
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
        () => _isSending(_share),
      );
      if (_room != room || _share != null) {
        await track.stop();
        return;
      }
      _share = track;
      await room.localParticipant!.publishVideoTrack(
        track,
        publishOptions: VideoPublishOptions(
          videoCodec: 'vp8',
          simulcast: false,
          backupVideoCodec: const BackupVideoCodec(enabled: false),
          screenShareEncoding: VideoEncoding(
            maxFramerate: encoding.frameRate,
            maxBitrate: encoding.bitrate,
          ),
        ),
      );
    } catch (_) {
      if (_share == track) _share = null;
      await track?.stop();
      throw const CallException('Could not share that.');
    }
    await _applyShareLimits();
    _refresh();
  }

  /// Has a program of its own capture and send it.
  Future<void> _startSeparateShare(Room room) async {
    final ask = _askToShare;
    final keys = _encryption?.keys;
    const problem = CallException('Could not share that.');
    if (ask == null || keys == null) throw problem;
    final SharePart part;
    try {
      part = await SharePart.start(_sharePart!);
    } on ProcessException {
      throw problem;
    }
    if (_room != room || _separateShare != null) return part.stop();
    final share = _separateShare = SeparateShare(
      name: shareConnectionOf(_me),
      part: part,
      keys: keys,
      askForPlace: ask,
      onChanged: () {
        if (_room != room) return;
        _limitSeparateShare();
        _refresh();
      },
    );
    unawaited(
      share.ended.then((why) {
        if (_separateShare != share) return;
        _separateShare = null;
        _shareNotice = why;
        _refresh();
      }),
    );
    await share.start(_partLimits(share));
  }

  /// Whether this is the second connection of our own device.
  bool _isOwnShare(Participant person) =>
      person.identity == shareConnectionOf(_me);

  /// What a separate share would use if the voice needed nothing.
  ShareEncoding _wantedFor(SeparateShare share) => _shareLimits.apply(
    frameRate: _shareFrameRate,
    sourceHeight: share.height,
    height: _shareHeight,
    mostKbps: _shareKbps,
  );

  PartLimits _partLimits(SeparateShare share) {
    final all = _wantedFor(share);
    final heights = [?_shareHeight, ?_shareLimits.maxHeight];
    return PartLimits.within(
      frameRate: all.frameRate,
      height: heights.isEmpty ? null : heights.reduce(min),
      kbps: _allowance.apply(all.bitrate ~/ 1000),
    );
  }

  void _limitSeparateShare() {
    final share = _separateShare;
    if (share != null && share.height != null) share.limit(_partLimits(share));
  }

  @override
  Future<void> stopShare() async {
    if (_separateShare case final share?) return share.stop();
    final sid = _shareSid;
    if (sid != null) await _room?.localParticipant?.removePublishedTrack(sid);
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
    final sentHeight = sent?['frameHeight'] as num?;
    final frames = sent?['framesEncoded'] as num? ?? 0;
    // Just after a change, the report is still about frames from before it.
    if (sentHeight != null && frames >= _shareSettledAt) {
      _shareSourceHeight = (sentHeight * (_shareEncoding?.shrinkBy ?? 1))
          .round();
    }
    final wanted = _shareLimits.apply(
      frameRate: _shareFrameRate,
      sourceHeight: _shareSourceHeight,
      height: _shareHeight,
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
    if (_microphoneInUse case final device?) {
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
    final microphone = _microphone;
    await _useDevice(() => rtc.Helper.selectAudioInput(device.id));
    for (final track in [?microphone, ...?_whispers?.tracks]) {
      track.deviceId = device.id;
    }
    _microphoneInUse = device;
  }

  @override
  Future<void> useSpeaker(AudioDevice device) =>
      _useDevice(() => rtc.Helper.selectAudioOutput(device.id));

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
  /// others. Whispers have nothing to do with them.
  double _volumeOf(
    RemoteParticipant person,
    TrackPublication publication, {
    required double others,
  }) {
    final speaker = _speakerOf(person, publication);
    final chosen = _volumes[speaker] ?? 1;
    if (_isSoundboard(publication)) return chosen * others * _soundboardVolume;
    if (_isWhisper(publication)) return chosen * _whisperVolume;
    return _isPriority(speaker) ? chosen : chosen * others;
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
        if (volume == (_played[id] ?? 1)) continue;
        _played[id] = volume;
        changes.add(_play(track, id, volume));
      }
    }
    _played.removeWhere((id, _) => !tracks.contains(id));
    _record();
    await changes.wait;
  }

  Future<void> _play(
    rtc.MediaStreamTrack track,
    String id,
    double volume,
  ) async {
    try {
      await rtc.Helper.setVolume(volume, track);
    } catch (_) {
      // The track is gone, or it is too new. The next look tries again.
      if (_played[id] == volume) _played.remove(id);
    }
  }

  // Measuring

  Future<void> _measureDelay() async {
    final pair = await _report(_microphone, 'candidate-pair');
    final seconds = pair?['currentRoundTripTime'] as num?;
    if (seconds == null) return;
    final delay = _delay = Duration(microseconds: (seconds * 1000000).round());
    final loss = await _voiceLost();
    if (_separateShare case final share?) {
      final wanted = _wantedFor(share);
      _allowance.look(delay: delay, loss: loss, wanted: wanted.bitrate ~/ 1000);
      _limitSeparateShare();
    } else {
      _allowance.rest(delay: delay, loss: loss);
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

  Future<void> _lookWhoIsTalking() async {
    final room = _room;
    if (room == null) return;
    // Without news, the others come back after a moment.
    if (_isLooking) return _followPriority(isHeard: false);
    _isLooking = true;
    var isHeard = false;
    try {
      final reports = await reportsOf(room);
      if (_room != room) return;
      final volumes = {
        for (final person in room.remoteParticipants.values)
          for (final publication in person.audioTrackPublications)
            publication.track?.mediaStreamTrack.id: _isDeafened
                ? 0.0
                // The level that the library reports is a moment old.
                : _volumeOf(person, publication, others: _priority.recent),
      };
      final isChanged = _talking.hear(
        reports,
        volumeOf: (track) => volumes[track] ?? 1,
        received: volumes.keys,
      );
      final isPlaying = _sounds?.position != null;
      if (isChanged || isPlaying != _wasPlayingSound) _refresh();
      _wasPlayingSound = isPlaying;
      isHeard = _isPriorityHeard;
    } catch (_) {
      // The connection is being rebuilt. The next look tries again.
    } finally {
      _isLooking = false;
    }
    if (_room == room) _followPriority(isHeard: isHeard);
  }

  void _followPriority({required bool isHeard}) {
    final wasOn = _priority.isOn;
    _priority.look(isHeard: isHeard);
    if (_priority.isOn != wasOn) _refresh();
    _movePriority();
    // Also for a track whose keys have only just said whose it is.
    unawaited(_applyVolumes());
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
      return const Center(child: Text('You are sharing your screen'));
    }
    final publication = _room?.remoteParticipants.values
        .expand((person) => person.videoTrackPublications)
        .where((publication) => publication.sid == share.id)
        .firstOrNull;
    final track = publication?.track;
    if (publication == null || track == null || !_isOpen(publication)) {
      return const SizedBox.shrink();
    }
    return VideoTrackRenderer(track, fit: VideoViewFit.contain);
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
    final room = _room;
    if (room == null) return;
    final keys = _keys;
    final people = <Participant>[
      ?room.localParticipant,
      ...room.remoteParticipants.values.where(_isPerson),
    ];
    final opening = <void Function()>[];
    _whispers?.silence();
    for (final publication in _publications(room)) {
      final track = publication.track;
      if (track is GatedMicrophone &&
          (_whispers?.tracks.contains(track) ?? false)) {
        continue;
      }
      // The soundboard opens its own track.
      if (track is GatedSound) continue;
      final isWanted = switch (track) {
        // Never one that is on its way out, or that nothing here knows about.
        GatedMicrophone() => track == _microphone && _mayTalk,
        LocalTrack() => true,
        RemoteAudioTrack() => !_isDeafened,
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
    final phase =
        _connection == CallPhase.inCall && !(_encryption?.hasKeys ?? false)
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
    final separateShare = switch (_separateShare) {
      final share? when share.height != null => CallShare(
        id: share.name,
        name: keys?.channel.nameOf(_me.split(':').first) ?? _me,
        isMine: true,
        isEncrypted: share.isEncrypted && (_encryption?.hasKeys ?? false),
      ),
      _ => null,
    };
    final shares = [
      for (final person in people)
        for (final publication in person.videoTrackPublications)
          if (publication.source == TrackSource.screenShareVideo &&
              !_isOwnShare(person))
            CallShare(
              id: publication.sid,
              name: _nameOf(_ownerOf(person, publication), person),
              isMine: person is LocalParticipant,
              isEncrypted: _isOpen(publication),
            ),
    ];
    final overdue = _overdue.update([
      // Without a connection, everything is closed for another reason.
      if (phase == CallPhase.inCall) ...[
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
          if (!share.isEncrypted) share.id,
      ],
    ], _clock.elapsed);
    state.value = CallState(
      phase: phase,
      isMuted: _isMuted,
      isDeafened: _isDeafened,
      maySpeak: _maySpeak,
      microphoneProblem: _problem,
      isMicrophoneOpen: _mayTalk && _isSending(_microphone),
      delay: _delay,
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
      shares: [?separateShare, ...shares],
      overdue: overdue,
      shareNotice: _shareNotice,
    );
  }

  Sender _describe(Participant person) => Sender(
    identity: person.identity,
    name: person.name,
    isMe: person is LocalParticipant,
    isMuted:
        person.audioTrackPublications
            .where(
              (publication) =>
                  !_isWhisper(publication) && !_isSoundboard(publication),
            )
            .firstOrNull
            ?.muted ??
        true,
    tracks: [
      for (final publication in person.trackPublications.values)
        // The app shows whispers apart from the call.
        if (!_isWhisper(publication))
          (
            owner: _ownerOf(person, publication),
            isAudio: publication.kind == TrackType.AUDIO,
            isSoundboard: _isSoundboard(publication),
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

  /// Our own name in the call. With real keys, the media server has no say in it.
  String get _me => _keys?.me ?? _room?.localParticipant?.identity ?? '';

  /// Whose keys a track uses. Before it has any, nothing of it is played.
  String _ownerOf(Participant person, TrackPublication publication) =>
      person is LocalParticipant
      ? _me
      : _encryption?.ownerOf(publication) ?? person.identity;

  /// Like [_ownerOf], and for a whisper whoever speaks.
  String _speakerOf(Participant person, TrackPublication publication) {
    final owner = _ownerOf(person, publication);
    return Whisper.isName(owner) ? person.identity : owner;
  }

  String _nameOf(String id, Participant person) =>
      _keys?.channel.nameOf(id.split(':').first) ??
      (person.name.isEmpty ? id : person.name);
}
