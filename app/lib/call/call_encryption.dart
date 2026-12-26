// The kit's encryption manager is not meant to be replaced, but the kit can
// lose the one report that encryption works. This one never does.
// ignore_for_file: invalid_use_of_internal_member

import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart';

import 'media_gate.dart';
import 'media_keys.dart';
import 'readable.dart';

/// Encrypts everything sent, decrypts everything received, and checks both.
///
/// It uses the media library's own AES-GCM encryption. It only attaches that
/// encryption to each track and watches what it reports.
class CallEncryption extends E2EEManager {
  CallEncryption._(super.keyProvider);

  /// Prepares encryption with one key that everyone in a test call types.
  static Future<CallEncryption> withTestKey(String testKey) async {
    final keys = await _Keys.create(shared: true);
    await keys.setSharedKey(testKey);
    return CallEncryption._(keys);
  }

  /// Prepares encryption with a key for each person, which come through [keys]. Send
  /// nothing before it has the first ones. [me] is our identity in the call.
  static Future<CallEncryption> withKeyForEach(String me) async {
    final provider = await _Keys.create(shared: false);
    final encryption = CallEncryption._(provider);
    encryption.keys = MediaKeys(
      me: me,
      write: (sender, slot, key) async {
        final isSet = await provider.keyProvider.setKey(
          participantId: sender,
          index: slot,
          key: key,
        );
        if (!isSet) throw StateError('The media library refused a key.');
      },
      use: encryption._sendWith,
      onFailed: () => encryption.onSendingFailed?.call(),
    );
    return encryption;
  }

  /// The key of each person, or null with a test key.
  MediaKeys? keys;

  Future<void> _sendWith(int slot) async {
    for (final MapEntry(key: id, value: sender) in _senders.entries.toList()) {
      var isSet = false;
      try {
        isSet = await sender.setKeyIndex(slot);
      } catch (_) {
        // The track may have gone, and then this does not matter.
      }
      if (!isSet && _senders[id] == sender) {
        throw StateError('The media library refused to change keys.');
      }
    }
  }

  /// Runs when a track may start or must stop.
  void Function()? onChanged;

  /// Runs when something this app sends is not encrypted.
  void Function()? onSendingFailed;

  /// Finds the codec of a track, or null when it stays unknown.
  @visibleForTesting
  Future<String?> Function(Track? track) readCodec = _codecInUse;

  final _gate = MediaGate();
  final _readable = Readable();
  final _cryptors = <String, rtc.FrameCryptor>{};

  /// Those of [_cryptors] that encrypt what we send.
  final _senders = <String, rtc.FrameCryptor>{};
  final _lastReports = <String, rtc.FrameCryptorState>{};
  EventsListener<RoomEvent>? _events;
  bool _isStopped = false;

  /// Whether a track may be sent or played.
  bool isWorkingOn(TrackPublication publication) =>
      _gate.isOpen(publication.sid) && _readable.isReadable(publication.sid);

  /// Checks that what arrives on every open track can be decrypted.
  Future<void> checkReadable(Iterable<TrackPublication> publications) async {
    for (final publication in publications.toList()) {
      final track = publication.track;
      if (track is! RemoteTrack || !_gate.isOpen(publication.sid)) continue;
      final List<rtc.StatsReport> reports;
      try {
        reports = await track.receiver?.getStats() ?? const [];
      } catch (_) {
        continue; // The connection is being rebuilt.
      }
      // The track may have gone while we waited.
      if (!_gate.isWatching(publication.sid)) continue;
      final before = isWorkingOn(publication);
      _readable.update(publication.sid, reports, isMuted: publication.muted);
      if (isWorkingOn(publication) != before) onChanged?.call();
    }
  }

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
      ..on<TrackUnsubscribedEvent>((event) => _detach(event.publication));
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
    // By now they could end the next call.
    onChanged = onSendingFailed = null;
    _gate.clear();
    // The provider takes no more keys once it is gone.
    await keys?.clear();
    await _events?.dispose();
    for (final cryptor in _cryptors.values.toList()) {
      await cryptor.dispose();
    }
    _cryptors.clear();
    _senders.clear();
    await keyProvider.keyProvider.dispose();
  }

  Future<void> _attach(
    TrackPublication publication,
    Future<rtc.FrameCryptor> Function() create,
  ) async {
    if (_isStopped) return;
    _gate.add(publication.sid);
    _readable.remove(publication.sid);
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
      if (publication is LocalTrackPublication) {
        _senders[publication.sid] = cryptor;
        final slot = keys == null ? 0 : keys!.slot;
        if (slot == null) throw StateError('There is no key yet.');
        await cryptor.setKeyIndex(slot);
      }
      await cryptor.setEnabled(true);
    } catch (_) {
      _fail(publication);
    }
  }

  Future<void> _detach(TrackPublication publication) async {
    _gate.remove(publication.sid);
    _readable.remove(publication.sid);
    _lastReports.remove(publication.sid);
    _senders.remove(publication.sid);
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
      case rtc.FrameCryptorState.FrameCryptorStateMissingKey
          when publication is RemoteTrackPublication:
        // They may have a new key a moment before we do.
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

  static Future<_Keys> create({required bool shared}) async {
    final random = Random.secure();
    final options = rtc.KeyProviderOptions(
      sharedKey: shared,
      ratchetSalt: Uint8List.fromList(defaultRatchetSalt.codeUnits),
      ratchetWindowSize: 0,
      failureTolerance: -1,
      uncryptedMagicBytes: Uint8List.fromList([
        for (var i = 0; i < 32; i++) random.nextInt(256),
      ]),
      discardFrameWhenCryptorNotReady: true,
      // Typed keys need the slow kind. Call keys are random already.
      keyDerivationAlgorithm: shared
          ? rtc.KeyDerivationAlgorithm.kPBKDF2
          : rtc.KeyDerivationAlgorithm.kHKDF,
    );
    return _Keys(
      await rtc.frameCryptorFactory.createDefaultKeyProvider(options),
      options,
    );
  }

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
