import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart';

import 'call_access.dart';
import 'call_details.dart';
import 'call_encryption.dart';
import 'call_room.dart';
import 'call_service.dart';
import 'check_microphone.dart';
import 'check_room.dart';
import 'gated_tracks.dart';
import 'incoming_tracks.dart';
import 'microphone_trouble.dart';
import 'microphone_use.dart';

/// The two ends are connections of this device. What goes between them is encrypted with a
/// key that is made here, for this one sentence, and never leaves this device.
class LiveKitCheckRoom implements CheckRoom {
  LiveKitCheckRoom(this._source);

  static const _longestWait = Duration(seconds: 10);
  static const _rate = 48000;

  final CheckMicrophone _source;

  _End? _sender;
  _End? _hearer;
  GatedMicrophone? _microphone;
  RemoteAudioTrack? _returned;
  Timer? _looks;
  final _meter = CallMeter();
  final _clock = Stopwatch()..start();

  var _isRecording = false;
  var _isClosed = false;
  final _ready = Completer<void>();
  final _failed = Completer<CheckFailure>();
  CheckFailure? _failure;

  @override
  CallDetails? get way => _way;
  CallDetails? _way;

  /// The connections themselves, so that tests can look at them and break them.
  @visibleForTesting
  Iterable<Room> get rooms => [?_sender?.room, ?_hearer?.room];

  @override
  Future<void> open(CheckPlace? place, {AudioDevice? microphone}) async {
    try {
      if (place != null) await _connect(place);
      _check();
      await _openMicrophone(microphone, isSent: place != null);
      _check();
      if (place == null) return;
      await _orFail(_publish());
      await _orFail(_ready.future);
    } on CheckRoomException {
      rethrow;
    } catch (_) {
      // What the kit says can hold the address or a token.
      throw const CheckRoomException(CheckFailure.lost);
    }
  }

  Future<void> _connect(CheckPlace place) async {
    final key = _newKey();
    final server = CallAccess.addressOf(place.server);
    // The one that hears comes first, so that nothing is sent before it could be checked.
    final hearer = _hearer = await _End.prepare(key, place.hearToken);
    _check();
    final sender = _sender = await _End.prepare(key, place.sendToken);
    _check();
    for (final end in [hearer, sender]) {
      end.encryption
        ..onChanged = _look
        ..onSendingFailed = () => _fail(CheckFailure.lost);
      void lost(RoomEvent _) => _fail(CheckFailure.lost);
      end.events
        ..on<ParticipantConnectedEvent>((_) => _look())
        ..on<TrackPublishedEvent>((_) => _look())
        ..on<TrackSubscribedEvent>((_) => _look())
        ..on<LocalTrackPublishedEvent>((_) => _look())
        // A check is over so soon that starting it again is easier than going on.
        ..on<LocalTrackUnpublishedEvent>(lost)
        ..on<TrackMutedEvent>(lost)
        ..on<RoomReconnectingEvent>(lost)
        ..on<RoomDisconnectedEvent>(lost);
    }
    await _orFail(hearer.connect(server));
    await _orFail(sender.connect(server));
    _look();
    _looks = Timer.periodic(
      const Duration(seconds: 1),
      (_) => unawaited(_measure()),
    );
  }

  /// 32 random bytes, in the letters that the kit takes for a key.
  static String _newKey() {
    final random = Random.secure();
    return base64Url.encode([for (var i = 0; i < 32; i++) random.nextInt(256)]);
  }

  Future<void> _openMicrophone(
    AudioDevice? device, {
    required bool isSent,
  }) async {
    try {
      final microphone = await _source.open(
        _mayPass,
        isSent: isSent,
        device: device,
      );
      if (_isClosed) {
        await microphone.stop();
        return;
      }
      _microphone = microphone;
    } catch (_) {
      throw const CheckRoomException(CheckFailure.microphone);
    }
  }

  Future<void> _publish() => _sender!.room.localParticipant!.publishAudioTrack(
    _microphone!,
    publishOptions: AudioPublishOptions(
      encoding: AudioEncoding(maxBitrate: _source.kbps * 1000),
    ),
  );

  /// Whether the microphone may carry something now.
  bool _mayPass() =>
      _isRecording &&
      !_isClosed &&
      _failure == null &&
      (_sender == null || _isAlone && _isSentEncrypted);

  bool get _isSentEncrypted {
    final sender = _sender;
    if (sender == null) return false;
    final sent = sender.room.localParticipant?.trackPublications.values ?? [];
    return sent.any(
      (one) => one.track == _microphone && sender.encryption.isWorkingOn(one),
    );
  }

  /// Whether each end sees nobody but the other one.
  bool get _isAlone {
    final (sender, hearer) = (_sender, _hearer);
    return sender != null &&
        hearer != null &&
        sender.seesOnly(hearer) &&
        hearer.seesOnly(sender);
  }

  /// Runs after every change. Closing comes before anything else.
  void _look() {
    final (sender, hearer) = (_sender, _hearer);
    if (_isClosed || sender == null || hearer == null) return;
    if (!_isAlone) return _fail(CheckFailure.notPrivate);
    _gate();
    for (final person in hearer.room.remoteParticipants.values) {
      for (final sent in person.audioTrackPublications) {
        if (sent.encryptionType == EncryptionType.kNone) continue;
        final track = sent.track;
        if (track == null) {
          if (!sent.subscribed && hearer.asked.add(sent.sid)) {
            unawaited(sent.subscribe());
          }
          continue;
        }
        final arrived = track.mediaStreamTrack;
        if (arrived is! IncomingTrack) continue;
        final isOpen = hearer.encryption.isWorkingOn(sent);
        if (isOpen && _returned != track) {
          _returned = track;
          unawaited(_receive(track, arrived));
        } else if (!isOpen) {
          arrived.isOpen = false;
        }
      }
    }
    if (_returned != null && _isSentEncrypted && !_ready.isCompleted) {
      _ready.complete();
    }
  }

  /// Opens what comes back, but plays none of it. It would mix with what the person says.
  Future<void> _receive(RemoteAudioTrack track, IncomingTrack arrived) async {
    try {
      await rtc.Helper.setVolume(0, arrived);
      if (!_isClosed && _returned == track) arrived.isOpen = true;
    } catch (_) {
      _fail(CheckFailure.lost);
    }
  }

  void _gate() {
    final track = _microphone?.mediaStreamTrack;
    if (track == null) return;
    final mayPass = _mayPass();
    if (track.enabled != mayPass) track.enabled = mayPass;
  }

  void _fail(CheckFailure failure) {
    if (_isClosed || _failure != null) return;
    _failed.complete(_failure = failure);
    _gate();
  }

  void _check() {
    if (_isClosed) throw const CheckRoomException(CheckFailure.lost);
    if (_failure case final failure?) throw CheckRoomException(failure);
  }

  /// Waits for [step], but not for long, and not once this has failed.
  Future<void> _orFail(Future<void> step) async {
    final failure = await Future.any<CheckFailure?>([
      _failed.future,
      step.then((_) => null),
      Future.delayed(_longestWait, () => CheckFailure.lost),
    ]);
    if (failure != null) throw CheckRoomException(failure);
    _check();
  }

  Future<void> _measure() async {
    final (sender, hearer) = (_sender, _hearer);
    if (_isClosed || sender == null || hearer == null) return;
    try {
      final reports = [
        ...await reportsOf(sender.room),
        ...await reportsOf(hearer.room),
      ];
      if (!_isClosed) _way = _meter.read(reports, _clock.elapsed);
    } catch (_) {
      // The connection is going away.
    }
  }

  @override
  Future<Sentence> record(
    Duration length, {
    required void Function(double level) onLevel,
  }) async {
    final microphone = _microphone!;
    final pieces = BytesBuilder();
    final levels = <double>[];
    final stops = [
      microphone.listenToLevel((level) {
        if (!_mayPass()) return;
        levels.add(level);
        onLevel(level);
      }),
      if (_sender == null)
        microphone.listen((sound) {
          if (_isRecording) pieces.add(sound);
        })
      else if (_returned case final returned?)
        returned.addAudioRenderer(
          options: const AudioRendererOptions(sampleRate: _rate),
          onFrame: (piece) => pieces.add(piece.data),
        ),
    ];
    final use = MicrophoneUse.shared;
    final before = MicrophoneUse.trouble.heard;
    use.isChecking = true;
    _isRecording = true;
    _gate();
    try {
      final failure = await Future.any<CheckFailure?>([
        _failed.future,
        Future.delayed(length, () => null),
      ]);
      if (failure != null) throw CheckRoomException(failure);
      _isRecording = false;
      _gate();
      if (_sender != null) {
        // The end of it is still on its way.
        await Future<void>.delayed(const Duration(milliseconds: 500));
        await _measure();
      }
    } finally {
      _isRecording = false;
      _gate();
      // Another check may be going on by now.
      if (!_isClosed) use.isChecking = false;
      for (final stop in stops) {
        unawaited(stop());
      }
    }
    final bytes = pieces.takeBytes();
    return (
      sound: bytes.buffer.asInt16List(
        bytes.offsetInBytes,
        bytes.lengthInBytes ~/ 2,
      ),
      levels: levels,
      isDistorted: isSentenceDistorted(before, MicrophoneUse.trouble.heard),
    );
  }

  @override
  Future<void> close() async {
    if (_isClosed) return;
    if (_isRecording) MicrophoneUse.shared.isChecking = false;
    _isRecording = false;
    _gate();
    _isClosed = true;
    _looks?.cancel();
    final microphone = _microphone;
    _microphone = null;
    _returned = null;
    final ends = [?_sender, ?_hearer];
    _sender = _hearer = null;
    await _briefly(microphone?.stop());
    await Future.wait([for (final end in ends) _briefly(end.close())]);
    _source.closed();
  }

  static Future<void> _briefly(Future<void>? step) async {
    try {
      await step?.timeout(const Duration(seconds: 3));
    } catch (_) {
      // It may still finish later. Nothing is sent any more.
    }
  }
}

/// One of the two connections.
class _End {
  _End._(this.room, this.encryption, this._token)
    : events = room.createListener();

  static Future<_End> prepare(String key, String token) async {
    final encryption = await CallEncryption.withTestKey(key);
    final room = callRoom(
      RoomOptions(
        encryption: E2EEOptions(keyProvider: encryption.keyProvider),
        stopLocalTrackOnUnpublish: false,
      ),
      CallConnections(decrypt: encryption.decrypt, encrypt: encryption.encrypt),
    );
    await encryption.takeOver(room);
    return _End._(room, encryption, token);
  }

  final Room room;
  final CallEncryption encryption;
  final EventsListener<RoomEvent> events;
  final String _token;
  late final identity = CallAccess.identityIn(_token);

  /// What we asked the media server for.
  final asked = <String>{};

  Future<void> connect(String server) =>
      room.connect(server, _token, connectOptions: callConnection);

  bool seesOnly(_End other) => room.remoteParticipants.values.every(
    (person) => person.identity == other.identity,
  );

  /// Never takes the encryption away from a connection that is still open.
  Future<void> close() async {
    encryption.stopAttaching();
    await events.dispose();
    await room.disconnect();
    await encryption.dispose();
    await room.dispose();
  }
}
