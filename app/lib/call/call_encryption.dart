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
  final _own = <Track, _Cryptor>{};
  final _incoming = <String, _Cryptor>{};
  final _retired = <_Cryptor>[];
  final _received = <TrackPublication, Track>{};
  EventsListener<RoomEvent>? _events;
  bool _isStopped = false;

  /// Whether a track may be sent or played.
  bool isWorkingOn(TrackPublication publication) => switch (publication.track) {
    final track? => _gate.isOpen(track),
    null => false,
  };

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
      ..on<LocalTrackPublishedEvent>((event) => _encrypt(event))
      ..on<TrackSubscribedEvent>((event) {
        final track = event.track;
        final cryptor = _incoming[track.receiver?.receiverId];
        if (_isStopped || cryptor == null) return;
        // Only the newest track of a publication is ever opened and closed.
        if (_received[event.publication] case final old? when old != track) {
          old.mediaStreamTrack.enabled = false;
          _gate.remove(old);
        }
        _received[event.publication] = track;
        _gate.add(track);
        cryptor.onReport = (state) =>
            _onReport(event.publication, track, cryptor, state);
      })
      ..on<LocalTrackUnpublishedEvent>((event) {
        final track = event.publication.track;
        if (track == null) return;
        _gate.remove(track);
        unawaited(_own.remove(track)?.dispose());
      })
      ..on<TrackUnsubscribedEvent>((event) {
        event.track.mediaStreamTrack.enabled = false;
        _gate.remove(event.track);
        _received.remove(event.publication);
        _incoming[event.track.receiver?.receiverId]?.onReport = null;
      });
  }

  /// Puts decryption on a receiver before anything arrives. It stays there, also
  /// when the receiver carries another track later.
  Future<void> decrypt(rtc.RTCRtpReceiver receiver) async {
    if (_isStopped) throw StateError('The call has ended.');
    final cryptor = _Cryptor(
      await rtc.frameCryptorFactory.createFrameCryptorForRtpReceiver(
        participantId: receiver.receiverId,
        receiver: receiver,
        algorithm: rtc.Algorithm.kAesGcm,
        keyProvider: keyProvider.keyProvider,
      ),
    );
    // A rebuilt connection uses the same names again.
    if (_incoming[receiver.receiverId] case final old?) _retired.add(old);
    _incoming[receiver.receiverId] = cryptor;
    await cryptor.start();
  }

  /// Checks that every open track still uses an allowed codec.
  Future<void> checkCodecsAgain(Iterable<TrackPublication> publications) =>
      Future.wait(
        publications.where(isWorkingOn).map((publication) async {
          final track = publication.track!;
          if (!await _usesAllowedCodec(track)) _fail(publication, track);
        }),
      );

  Future<bool> _usesAllowedCodec(Track track) async {
    try {
      final codec = await readCodec(track);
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
    for (final cryptor in [..._own.values, ..._incoming.values, ..._retired]) {
      await cryptor.dispose();
    }
    _own.clear();
    _incoming.clear();
    _retired.clear();
    await keyProvider.keyProvider.dispose();
  }

  Future<void> _encrypt(LocalTrackPublishedEvent event) async {
    final track = event.publication.track;
    if (_isStopped || track == null) return;
    _gate.add(track);
    try {
      final cryptor = _Cryptor(
        await rtc.frameCryptorFactory.createFrameCryptorForRtpSender(
          participantId: event.participant.identity,
          sender: track.sender!,
          algorithm: rtc.Algorithm.kAesGcm,
          keyProvider: keyProvider.keyProvider,
        ),
      );
      cryptor.onReport = (state) =>
          _onReport(event.publication, track, cryptor, state);
      final previous = _own[track];
      _own[track] = cryptor;
      previous?.onReport = null;
      await previous?.dispose();
      await cryptor.start();
    } catch (_) {
      _fail(event.publication, track);
    }
  }

  Future<void> _onReport(
    TrackPublication publication,
    Track track,
    _Cryptor cryptor,
    rtc.FrameCryptorState state,
  ) async {
    switch (state) {
      case rtc.FrameCryptorState.FrameCryptorStateNew:
      case rtc.FrameCryptorState.FrameCryptorStateKeyRatcheted:
        break;
      case rtc.FrameCryptorState.FrameCryptorStateOk:
        final isAllowed = await _usesAllowedCodec(track);
        if (cryptor.lastReport != state) return;
        if (!isAllowed) {
          _fail(publication, track);
        } else {
          _gate.confirm(track);
          onChanged?.call();
        }
      case rtc.FrameCryptorState.FrameCryptorStateDecryptionFailed:
        // The library dropped something it could not decrypt, such as the
        // silence that the server sends for a muted person.
        _gate.pause(track);
        onChanged?.call();
      case rtc.FrameCryptorState.FrameCryptorStateMissingKey:
      case rtc.FrameCryptorState.FrameCryptorStateEncryptionFailed:
      case rtc.FrameCryptorState.FrameCryptorStateInternalError:
        _fail(publication, track);
    }
  }

  void _fail(TrackPublication publication, Track track) {
    // Problems on a track that has already gone do not matter.
    if (!_gate.isWatching(track)) return;
    _gate.fail(track);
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

/// The library's encryption on one sender or receiver. It reports only changes, so
/// this remembers the last one.
class _Cryptor {
  _Cryptor(this._cryptor) {
    _cryptor.onFrameCryptorStateChanged = (_, state) {
      lastReport = state;
      _onReport?.call(state);
    };
  }

  final rtc.FrameCryptor _cryptor;
  rtc.FrameCryptorState? lastReport;
  void Function(rtc.FrameCryptorState state)? _onReport;

  /// Also gets the last report, if there was one.
  set onReport(void Function(rtc.FrameCryptorState state)? listener) {
    _onReport = listener;
    if (lastReport case final state?) listener?.call(state);
  }

  Future<void> start() async {
    await _cryptor.setKeyIndex(0);
    await _cryptor.setEnabled(true);
  }

  Future<void> dispose() => _cryptor.dispose();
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
