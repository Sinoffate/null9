// The kit's encryption manager is not meant to be replaced, but the kit can
// lose the one report that encryption works. This one never does.
// ignore_for_file: invalid_use_of_internal_member

import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart';

import 'media_gate.dart';

/// Encrypts everything sent, decrypts everything received, and checks both.
///
/// It uses the media library's own AES-GCM encryption. It only attaches that
/// encryption to each track and watches what it reports.
class CallEncryption extends E2EEManager {
  CallEncryption._(super.keyProvider);

  /// Prepares encryption with one key that everyone in a test call types.
  static Future<CallEncryption> withTestKey(String testKey) async {
    final options = rtc.KeyProviderOptions(
      sharedKey: true,
      ratchetSalt: Uint8List.fromList(defaultRatchetSalt.codeUnits),
      ratchetWindowSize: 0,
      failureTolerance: -1,
      uncryptedMagicBytes: _randomBytes(32),
      discardFrameWhenCryptorNotReady: true,
    );
    final keys = _Keys(
      await rtc.frameCryptorFactory.createDefaultKeyProvider(options),
      options,
    );
    await keys.setSharedKey(testKey);
    return CallEncryption._(keys);
  }

  static Uint8List _randomBytes(int length) {
    final random = Random.secure();
    return Uint8List.fromList([
      for (var i = 0; i < length; i++) random.nextInt(256),
    ]);
  }

  /// Runs when a track may start or must stop.
  void Function()? onChanged;

  /// Runs when something this app sends is not encrypted.
  void Function()? onSendingFailed;

  /// Finds the codec of a track, or null when it stays unknown.
  @visibleForTesting
  Future<String?> Function(Track? track) readCodec = _codecInUse;

  final _gate = MediaGate();
  final _cryptors = <String, rtc.FrameCryptor>{};
  final _lastReports = <String, rtc.FrameCryptorState>{};
  EventsListener<RoomEvent>? _events;
  bool _isStopped = false;

  /// Whether a track may be sent or played.
  bool isWorkingOn(TrackPublication publication) =>
      _gate.isOpen(publication.sid);

  /// Takes over encryption for a room. Call this before connecting.
  Future<void> takeOver(Room room) async {
    await setup(room);
    room.engine.setE2eeManager(this);
  }

  /// Null9 does not use LiveKit's data messages, so none are read.
  @override
  Future<Uint8List?> handleEncryptedData({
    required Uint8List data,
    required Uint8List iv,
    required String participantIdentity,
    required int keyIndex,
  }) async => null;

  @override
  Future<void> setup(Room room) async {
    _events = room.createListener()
      ..on<LocalTrackPublishedEvent>(
        (event) => _attach(
          event.publication,
          () => rtc.frameCryptorFactory.createFrameCryptorForRtpSender(
            participantId: event.participant.identity,
            sender: event.publication.track!.sender!,
            algorithm: rtc.Algorithm.kAesGcm,
            keyProvider: keyProvider.keyProvider,
          ),
        ),
      )
      ..on<TrackSubscribedEvent>(
        (event) => _attach(
          event.publication,
          () => rtc.frameCryptorFactory.createFrameCryptorForRtpReceiver(
            participantId: event.participant.identity,
            receiver: event.track.receiver!,
            algorithm: rtc.Algorithm.kAesGcm,
            keyProvider: keyProvider.keyProvider,
          ),
        ),
      )
      ..on<LocalTrackUnpublishedEvent>((event) => _detach(event.publication))
      ..on<TrackUnsubscribedEvent>((event) {
        // Its receiver may carry something else next, so close it before it
        // loses its decryption.
        event.track.mediaStreamTrack.enabled = false;
        _detach(event.publication);
      });
  }

  /// Checks that every open track still uses an allowed codec.
  Future<void> checkCodecsAgain(Iterable<TrackPublication> publications) =>
      Future.wait(
        publications.where(isWorkingOn).map((publication) async {
          if (!await _usesAllowedCodec(publication)) _fail(publication);
        }),
      );

  Future<bool> _usesAllowedCodec(TrackPublication publication) async {
    try {
      final codec = await readCodec(publication.track);
      return codec != null && isAllowedCodec(codec);
    } catch (_) {
      return false;
    }
  }

  /// Closes every track until its encryption is seen working again.
  void checkEverythingAgain() => _gate.clear();

  /// Call this before leaving starts to take the connection apart. A track that
  /// is only now being sent would lose its sender while encryption is attached,
  /// and the media library crashes on that. Without encryption it stays closed.
  void stopAttaching() => _isStopped = true;

  /// Call this only once the connection is closed.
  Future<void> dispose() async {
    stopAttaching();
    _gate.clear();
    await _events?.dispose();
    for (final cryptor in _cryptors.values.toList()) {
      await cryptor.dispose();
    }
    _cryptors.clear();
    await keyProvider.keyProvider.dispose();
  }

  Future<void> _attach(
    TrackPublication publication,
    Future<rtc.FrameCryptor> Function() create,
  ) async {
    if (_isStopped) return;
    _gate.add(publication.sid);
    try {
      final cryptor = await create();
      final previous = _cryptors[publication.sid];
      _cryptors[publication.sid] = cryptor;
      // Listen before anything else happens. The report comes only once.
      cryptor.onFrameCryptorStateChanged = (_, state) {
        if (_cryptors[publication.sid] == cryptor) {
          _onReport(publication, state);
        }
      };
      await previous?.dispose();
      await cryptor.setKeyIndex(0);
      await cryptor.setEnabled(true);
    } catch (_) {
      _fail(publication);
    }
  }

  Future<void> _detach(TrackPublication publication) async {
    _gate.remove(publication.sid);
    _lastReports.remove(publication.sid);
    await _cryptors.remove(publication.sid)?.dispose();
  }

  Future<void> _onReport(
    TrackPublication publication,
    rtc.FrameCryptorState state,
  ) async {
    _lastReports[publication.sid] = state;
    switch (state) {
      case rtc.FrameCryptorState.FrameCryptorStateNew:
      case rtc.FrameCryptorState.FrameCryptorStateKeyRatcheted:
        break;
      case rtc.FrameCryptorState.FrameCryptorStateOk:
        final isAllowed = await _usesAllowedCodec(publication);
        if (_lastReports[publication.sid] != state) return;
        if (!isAllowed) {
          _fail(publication);
        } else {
          _gate.confirm(publication.sid);
          onChanged?.call();
        }
      case rtc.FrameCryptorState.FrameCryptorStateDecryptionFailed:
        // The library dropped something it could not decrypt, such as the
        // silence that the server sends for a muted person.
        _gate.pause(publication.sid);
        onChanged?.call();
      case rtc.FrameCryptorState.FrameCryptorStateMissingKey:
      case rtc.FrameCryptorState.FrameCryptorStateEncryptionFailed:
      case rtc.FrameCryptorState.FrameCryptorStateInternalError:
        _fail(publication);
    }
  }

  void _fail(TrackPublication publication) {
    // Problems on a track that has already gone do not matter.
    if (!_gate.isWatching(publication.sid)) return;
    _gate.fail(publication.sid);
    onChanged?.call();
    if (publication is LocalTrackPublication) onSendingFailed?.call();
  }

  /// Reads the codec from the media library here, not from the server's word.
  static Future<String?> _codecInUse(Track? track) async {
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (track != null && DateTime.now().isBefore(deadline)) {
      final reports = switch (track) {
        LocalTrack() => await track.sender?.getStats(),
        RemoteTrack() => await track.receiver?.getStats(),
        _ => null,
      };
      final codec = codecFromReports(reports ?? const []);
      if (codec != null) return codec;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return null;
  }
}

/// Keys that no server message can change.
class _Keys extends BaseKeyProvider {
  _Keys(super.keyProvider, super.options);

  @override
  Future<void> setSifTrailer(Uint8List trailer) async {}
}

/// The codec that one track uses, from the media library's reports about it.
String? codecFromReports(List<rtc.StatsReport> reports) {
  final stream = reports
      .where((r) => r.type == 'outbound-rtp' || r.type == 'inbound-rtp')
      .firstOrNull;
  final id = stream?.values['codecId'];
  return reports
          .where((r) => r.type == 'codec' && r.id == id)
          .firstOrNull
          ?.values['mimeType']
      as String?;
}
