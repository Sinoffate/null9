import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart';

import 'call_access.dart';
import 'call_encryption.dart';
import 'call_service.dart';
import 'constant_bitrate.dart';
import 'gated_tracks.dart';
import 'share_support.dart';
import 'tolerant_connectivity.dart';

/// Calls through a LiveKit media server.
///
/// Nothing is sent or played until [CallEncryption] says that encryption works on
/// it. Real call keys come with the design in `docs/call-keys.md`.
class LiveKitCallService implements CallService {
  LiveKitCallService() {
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
  final ShareSupport shareSupport = ShareSupport.detect(
    operatingSystem: Platform.operatingSystem,
    environment: Platform.environment,
  );

  CallEncryption? _encryption;
  Room? _room;
  EventsListener<RoomEvent>? _events;
  GatedMicrophone? _microphone;
  GatedScreen? _share;
  bool _isMuted = false;

  /// The connection itself, so that tests can break it.
  @visibleForTesting
  Room? get room => _room;

  @override
  Future<void> join(CallAccess access) async {
    if (state.value.phase != CallPhase.idle) {
      throw const CallException('You are already in a call.');
    }
    state.value = const CallState(phase: CallPhase.joining);
    _isMuted = false;
    var problem = 'Could not set up encryption.';
    try {
      final encryption = _encryption = await CallEncryption.withTestKey(
        access.testKey,
      );
      // The options mark what we send as encrypted. The manager does the work.
      final room = _room = roomWithConstantBitrate(
        RoomOptions(
          encryption: E2EEOptions(keyProvider: encryption.keyProvider),
        ),
      );
      encryption
        ..onChanged = _refresh
        ..onSendingFailed = () =>
            _end('Encryption stopped working, so you left the call.');
      await encryption.takeOver(room);
      _listen(room);
      problem = 'Could not join. Check the address and the token.';
      await room.connect(
        access.server,
        access.token,
        connectOptions: const ConnectOptions(autoSubscribe: false),
      );
      _receiveAll(room);
      problem = 'Could not use the microphone.';
      await _sendMicrophone(room);
    } catch (_) {
      await _close();
      state.value = const CallState();
      throw CallException(problem);
    }
    _refresh(CallPhase.inCall);
  }

  @override
  Future<void> leave() async {
    await _close();
    state.value = const CallState();
  }

  Future<void> _end(String notice) async {
    if (_room == null) return;
    await _close();
    state.value = CallState(notice: notice);
  }

  Future<void> _close() async {
    final room = _room;
    final events = _events;
    final encryption = _encryption;
    _room = null;
    _events = null;
    _encryption = null;
    _microphone = null;
    _share = null;
    await events?.dispose();
    await room?.disconnect();
    await encryption?.dispose();
    await room?.dispose();
  }

  void _listen(Room room) {
    _events = room.createListener()
      ..on<TrackPublishedEvent>((event) => _receive(event.publication))
      ..on<TrackSubscribedEvent>(_onReceiving)
      ..on<TrackUnsubscribedEvent>((_) => _refresh())
      ..on<LocalTrackPublishedEvent>((_) => _refresh())
      ..on<LocalTrackUnpublishedEvent>((event) {
        if (event.publication.track == _share) _share = null;
        _refresh();
      })
      ..on<ParticipantConnectedEvent>((_) => _refresh())
      ..on<ParticipantDisconnectedEvent>((_) => _refresh())
      ..on<ParticipantNameUpdatedEvent>((_) => _refresh())
      ..on<TrackMutedEvent>((event) {
        // Whoever runs the call can mute someone too.
        if (event.publication.track == _microphone) _isMuted = true;
        _refresh();
      })
      ..on<TrackUnmutedEvent>((_) => _refresh())
      ..on<RoomResumingEvent>((_) => _refresh(CallPhase.reconnecting))
      ..on<RoomReconnectingEvent>((_) {
        // Every track is sent again on a new connection, so check them again.
        _encryption?.checkEverythingAgain();
        _refresh(CallPhase.reconnecting);
      })
      ..on<RoomReconnectedEvent>((_) {
        _refresh(CallPhase.inCall);
        _receiveAll(room);
        unawaited(_encryption?.checkCodecsAgain(_publications(room)));
      })
      ..on<RoomDisconnectedEvent>(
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

  // Receiving

  /// The kit announces only what appears while connected, so ask for the rest.
  void _receiveAll(Room room) => room.remoteParticipants.values
      .expand((person) => person.trackPublications.values)
      .forEach(_receive);

  void _receive(RemoteTrackPublication publication) {
    final isWanted =
        publication.source == TrackSource.microphone ||
        publication.source == TrackSource.screenShareVideo;
    if (isWanted && publication.encryptionType != EncryptionType.kNone) {
      unawaited(publication.subscribe());
    }
    _refresh();
  }

  Future<void> _onReceiving(TrackSubscribedEvent event) async {
    _refresh();
    // The kit switches a track on when it starts, so close it again after that.
    await event.track.start();
    await Future<void>.delayed(Duration.zero);
    _refresh();
  }

  // Sending

  Future<void> _sendMicrophone(Room room) async {
    final track = _microphone = await GatedMicrophone.open(
      () => !_isMuted && _isSending(_microphone),
    );
    await room.localParticipant!.publishAudioTrack(
      track,
      publishOptions: const AudioPublishOptions(
        encoding: AudioEncoding(maxBitrate: 96000),
      ),
    );
  }

  @override
  Future<void> setMuted(bool muted) async {
    final track = _microphone;
    if (track == null) return;
    _isMuted = muted;
    // Close the microphone first, without waiting for the server.
    _refresh();
    if (muted) {
      await track.mute();
    } else {
      await track.unmuteByPerson();
    }
    _isMuted = track.muted;
    _refresh();
  }

  @override
  Future<List<ShareSource>> shareSources() async {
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
  Future<void> startShare(ShareSource source, {required int frameRate}) async {
    final room = _room;
    if (room == null || _share != null) return;
    GatedScreen? track;
    try {
      track = _share = await GatedScreen.open(
        ScreenShareCaptureOptions(
          sourceId: source.id,
          maxFrameRate: frameRate.toDouble(),
        ),
        () => _isSending(_share),
      );
      await room.localParticipant!.publishVideoTrack(
        track,
        publishOptions: VideoPublishOptions(
          videoCodec: 'vp8',
          simulcast: false,
          backupVideoCodec: const BackupVideoCodec(enabled: false),
          screenShareEncoding: VideoEncoding(
            maxFramerate: frameRate,
            maxBitrate: shareBitrate(frameRate),
          ),
        ),
      );
    } catch (_) {
      _share = null;
      await track?.stop();
      throw const CallException('Could not share that.');
    }
    _refresh();
  }

  @override
  Future<void> stopShare() async {
    final sid = _shareSid;
    if (sid != null) await _room?.localParticipant?.removePublishedTrack(sid);
  }

  String? get _shareSid => _room?.localParticipant?.trackPublications.values
      .where((publication) => publication.track == _share)
      .firstOrNull
      ?.sid;

  // Devices

  @override
  Future<List<AudioDevice>> microphones() => _devices('audioinput');

  @override
  Future<List<AudioDevice>> speakers() => _devices('audiooutput');

  Future<List<AudioDevice>> _devices(String kind) async => [
    for (final device in await Hardware.instance.enumerateDevices(type: kind))
      AudioDevice(id: device.deviceId, name: device.label),
  ];

  @override
  Future<void> useMicrophone(AudioDevice device) =>
      _useDevice(() => rtc.Helper.selectAudioInput(device.id));

  @override
  Future<void> useSpeaker(AudioDevice device) =>
      _useDevice(() => rtc.Helper.selectAudioOutput(device.id));

  Future<void> _useDevice(Future<void> Function() select) async {
    try {
      await select();
    } catch (_) {
      throw const CallException('Could not switch to that device.');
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
  void _refresh([CallPhase? phase]) {
    final room = _room;
    if (room == null) return;
    final people = <Participant>[
      ?room.localParticipant,
      ...room.remoteParticipants.values,
    ];
    for (final publication in _publications(room)) {
      final isMyMutedMicrophone = publication.track == _microphone && _isMuted;
      publication.track?.mediaStreamTrack.enabled =
          _isOpen(publication) && !isMyMutedMicrophone;
    }
    state.value = CallState(
      phase: phase ?? state.value.phase,
      isMuted: _isMuted,
      people: [for (final person in people) _describe(person)],
      shares: [
        for (final person in people)
          for (final publication in person.videoTrackPublications)
            if (publication.source == TrackSource.screenShareVideo)
              CallShare(
                id: publication.sid,
                name: _nameOf(person),
                isMine: person is LocalParticipant,
                isEncrypted: _isOpen(publication),
              ),
      ],
    );
  }

  CallPerson _describe(Participant person) {
    final tracks = person.trackPublications.values;
    return CallPerson(
      id: person.identity,
      name: _nameOf(person),
      isMe: person is LocalParticipant,
      isMuted: person is LocalParticipant ? _isMuted : person.isMuted,
      isEncrypted: tracks.isNotEmpty && tracks.every(_isOpen),
    );
  }

  String _nameOf(Participant person) =>
      person.name.isEmpty ? person.identity : person.name;
}

/// Bits per second for a share: 8 million at 30 frames per second, and more or
/// less for other rates. The settings check in issue 29 will replace this.
@visibleForTesting
int shareBitrate(int frameRate) =>
    (8000000 * frameRate / 30).clamp(4000000, 40000000).round();
