// The kit's encryption manager is not meant to be replaced, but the kit can
// lose the one report that encryption works. This one never does.
// ignore_for_file: implementation_imports, invalid_use_of_internal_member

import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:flutter_webrtc/src/native/rtc_rtp_sender_impl.dart';
import 'package:livekit_client/livekit_client.dart';

import '../debug_log/call_entries.dart';
import '../debug_log/debug_log.dart';
import 'media_gate.dart';
import 'media_keys.dart';
import 'readable.dart';
import 'share_support.dart';

/// Encrypts everything sent, decrypts everything received, and checks both.
///
/// It uses the media library's own AES-GCM encryption. It only attaches that
/// encryption to each track and watches what it reports.
class CallEncryption extends E2EEManager {
  CallEncryption._(super.keyProvider);

  /// Prepares encryption with one key that everyone in a test call types, or that this
  /// device made up for the two ends of a sound check.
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
    encryption.keys = encryption._makeKeys(
      me,
      sound: soundKeyOf(me),
      camera: cameraKeyOf(me),
      onFailed: () => encryption.onSendingFailed?.call(),
    );
    return encryption;
  }

  /// A place for keys under the name [me]. What is sent with them uses that name too.
  MediaKeys _makeKeys(
    String me, {
    String? sound,
    String? camera,
    required void Function() onFailed,
    void Function(int slot)? onUsing,
  }) {
    late final MediaKeys made;
    return made = MediaKeys(
      me: me,
      sound: sound,
      camera: camera,
      write: (place, slot, key) async {
        final isSet = await keyProvider.keyProvider.setKey(
          participantId: place,
          index: slot,
          key: key,
        );
        if (!isSet) throw StateError('The media library refused a key.');
      },
      use: (slot) => _sendWith(made, slot),
      onFailed: onFailed,
      onUsing: onUsing,
    );
  }

  /// The key of each person, or null with a test key.
  MediaKeys? keys;

  /// Whether we are in the group of the call. Without it, nothing is sent or played.
  bool hasKeys = true;

  /// Whether nothing may be sent for now, although there are keys. What comes in still plays.
  bool isHeld = false;

  /// Whether anything may be sent.
  bool get maySend => hasKeys && !isHeld;

  // Some tracks have keys of their own, which never mix with those of the call. Such a
  // track is published under the name of its keys.

  /// How the names of such tracks begin. They are never opened with a key of the call.
  static const _ownKeys = [
    'watch:',
    'watch-sound:',
    'watch-voice:',
    'whisper:',
  ];

  /// Whether a track with this name has keys of its own.
  static bool hasOwnKeys(String name) => _ownKeys.any(name.startsWith);

  // The sounds from a soundboard and the picture from a camera go out at the same time as
  // the voice, so each has a key of its own too. They come and go with the one for the voice.

  /// What a track with the sounds from a soundboard is called.
  static const soundTrack = 'sound';

  final _sounds = <LocalTrack>{};

  /// What is sent on [track] is encrypted with our key for sounds. Call this before
  /// publishing it.
  void useForSounds(LocalTrack track) => _sounds.add(track);

  /// What the picture from a camera is called.
  static const cameraTrack = 'camera';

  final _cameras = <LocalTrack, _OwnCamera>{};

  /// What is sent on [track] is encrypted with our key for the camera. Call this before
  /// publishing it.
  ///
  /// It may go out in several sizes at once under that one key, because one encryptor
  /// does them all and never repeats a nonce. A second encryptor with this key could. So
  /// publish a camera only once at a time, with dynacast and backup codecs off: both can
  /// start a stream again, and a backup codec has an encryptor of its own.
  ///
  /// [onFailed] runs when it can't be encrypted. The call goes on without it.
  void useForCamera(LocalTrack track, {required void Function() onFailed}) {
    if (track is! LocalVideoTrack || track.source != TrackSource.camera) {
      throw ArgumentError('Only a camera may use this key.');
    }
    _cameras[track] = _OwnCamera(onFailed);
  }

  final _sentWith = <LocalTrack, SentKeys>{};
  final _receivedWith =
      <String, ({String sender, TrackSource source, MediaKeys keys})>{};

  /// Makes a place for keys that we send something with. [onChanged] runs when new ones
  /// are in use, and [onFailed] when something cannot be encrypted. Another program that
  /// sends with them can send [sound] too.
  SentKeys sendWith(
    String name, {
    String? sound,
    required void Function() onChanged,
    required void Function() onFailed,
  }) {
    late final SentKeys made;
    return made = SentKeys._(
      name,
      _makeKeys(
        name,
        onFailed: onFailed,
        onUsing: (slot) {
          made._slot = slot;
          onChanged();
        },
      ),
      onFailed,
      sound,
    );
  }

  /// Everything sent on [track] is encrypted with [keys] and nothing else. Call this
  /// before publishing it.
  void useFor(LocalTrack track, SentKeys keys) => _sentWith[track] = keys;

  /// Call this once [track] has stopped for good.
  void forgetTrack(LocalTrack track) {
    _sentWith.remove(track);
    _sounds.remove(track);
    _cameras.remove(track);
  }

  /// Lets us open the track [name] when it is a [source] from [sender], who is an
  /// identity in the room.
  MediaKeys receiveWith(
    String name, {
    required String sender,
    required TrackSource source,
  }) {
    final keys = _makeKeys(name, onFailed: () => stopReceiving(name));
    _receivedWith[name] = (sender: sender, source: source, keys: keys);
    return keys;
  }

  /// Whether [receiveWith] still holds for the track [name], and for [sender] if given.
  bool isReceiving(String name, {String? sender}) =>
      switch (_receivedWith[name]) {
        final own? => sender == null || own.sender == sender,
        null => false,
      };

  /// The names of the tracks with keys of their own that we would open.
  Iterable<String> get received => _receivedWith.keys;

  bool _isPictureWatched(String? name) =>
      _receivedWith[name]?.source == TrackSource.screenShareVideo;

  /// Whether the media server's [track] in [room] is the picture of a share that we would
  /// open. The server could lie about it, and [setNewer] makes that harmless.
  bool isWatched(Room room, String track) =>
      room.remoteParticipants.values.any((person) {
        final publication = person.trackPublications[track];
        final own = _receivedWith[publication?.name];
        return own != null &&
            own.sender == person.identity &&
            own.source == TrackSource.screenShareVideo &&
            publication!.source == own.source;
      });

  /// The receivers that may get a newer format than H.264.
  final _newer = <String>{};

  /// Says whether [receiver] may get a newer format. If so, it loses every key but that of a
  /// share that we watch, and gets no other. A camera in such a format is then never
  /// decrypted, and so never reaches the decoder.
  Future<void> setNewer(rtc.RTCRtpReceiver receiver, bool mayBeNewer) async {
    final id = receiver.receiverId;
    if (!mayBeNewer) {
      _newer.remove(id);
      return;
    }
    _newer.add(id);
    final cryptor = _incoming[id];
    if (cryptor == null) return;
    final track = cryptor.track;
    if (track != null && _isPictureWatched(_owners[track])) return;
    if (track != null) _close(track);
    cryptor.release();
    final before = cryptor.keys;
    cryptor.keys = null;
    await before?.place(id, null);
  }

  /// Closes the track [name], and tells the media server to send no more of it. To open it
  /// again, it has to be asked for again, because a track gets its keys when it arrives.
  void stopReceiving(String name) {
    unawaited(_receivedWith.remove(name)?.keys.clear());
    for (final MapEntry(key: publication, value: track)
        in _received.entries.toList()) {
      if (_owners[track] != name) continue;
      _close(track);
      if (publication is RemoteTrackPublication) {
        // Without a connection there is nothing to end.
        publication.unsubscribe().ignore();
      }
    }
  }

  /// The keys that something from someone else must use, and the name that they are under.
  /// With null, it is never opened. What the media server says here is not trusted: with
  /// the wrong keys, there is nothing to hear or see.
  ({String name, MediaKeys keys})? _keysFor(TrackSubscribedEvent event) {
    final sender = event.participant.identity;
    final name = event.publication.name;
    if (!hasOwnKeys(name)) {
      final call = keys;
      final key = _callKeyFor(event);
      return call == null || key == null ? null : (name: key, keys: call);
    }
    final own = _receivedWith[name];
    final isIt =
        own != null &&
        own.sender == sender &&
        own.source == event.publication.source &&
        // The server says what the source is, but not what kind of track this is.
        _isSound(own.source) == (event.track is RemoteAudioTrack);
    return isIt ? (name: name, keys: own.keys) : null;
  }

  /// The name of the key of the call that something must use, or null if it has none. A
  /// share always has keys of its own.
  static String? _callKeyFor(TrackSubscribedEvent event) {
    final sender = event.participant.identity;
    final TrackPublication(:name, :source) = event.publication;
    // Something that claims to be a camera in any way is one in every way.
    if (name == cameraTrack || source == TrackSource.camera) {
      return name == cameraTrack &&
              source == TrackSource.camera &&
              event.track is RemoteVideoTrack
          ? cameraKeyOf(sender)
          : null;
    }
    if (event.track is! RemoteAudioTrack) return null;
    return name == soundTrack ? soundKeyOf(sender) : sender;
  }

  static bool _isSound(TrackSource source) =>
      source == TrackSource.microphone ||
      source == TrackSource.screenShareAudio;

  /// Whether what we send on [track] has the keys that it should have.
  bool _hasRightKeys(Track track) =>
      track is! LocalTrack ||
      keys == null ||
      _own[track]?.keys == (_sentWith[track]?.keys ?? _callKeys(track)) &&
          _own[track]?.place == _placeOf(_sentWith[track], track);

  /// The name of the key that something we send must use.
  String? _placeOf(SentKeys? own, LocalTrack? track) =>
      own?.keys.me ??
      (_sounds.contains(track)
          ? keys?.sound
          : _cameras.containsKey(track)
          ? keys?.camera
          : keys?.me);

  /// The keys of the call, if [track] is a microphone or our camera. A share always has its
  /// own.
  MediaKeys? _callKeys(LocalTrack track) =>
      _cameras.containsKey(track) ||
          track is LocalAudioTrack && track.source == TrackSource.microphone
      ? keys
      : null;

  Future<void> _sendWith(MediaKeys keys, int slot) async {
    for (final sender in _senders.values.toList()) {
      if (!sender.mayStart || sender.keys != keys) continue;
      var isSet = false;
      try {
        isSet = await sender.start(slot);
      } catch (_) {
        // The track may have gone, and then this does not matter.
      }
      if (!isSet && _senders.containsValue(sender)) {
        throw StateError('The media library refused to change keys.');
      }
    }
  }

  /// Runs when a track may start or must stop.
  void Function()? onChanged;

  /// Runs each time something from someone else may not be played any more for good.
  void Function(Track track)? onClosed;

  /// Runs when something this app sends is not encrypted.
  void Function()? onSendingFailed;

  /// Runs when the pictures of a track can't be read, or not any more for [_longStall],
  /// although they arrive. It gets their codec if it is known. For pictures that never
  /// started, that is only the media server's word.
  void Function(
    TrackPublication publication,
    String? codec, {
    required bool hasPlayed,
  })?
  onUnreadable;

  /// Checks in a row. They are 2 seconds apart, and a lost picture or a busy computer can
  /// take one of them.
  static const _longStall = 4;

  /// Finds the codec of a track, or null when it stays unknown.
  @visibleForTesting
  Future<String?> Function(Track? track) readCodec = _codecInUse;

  final _gate = MediaGate();
  final _readable = Readable();
  final _neverStarted = NeverStarted();
  final _senders = <String, _Cryptor>{};
  final _own = <Track, _Cryptor>{};
  final _incoming = <String, _Cryptor>{};
  final _retired = <_Cryptor>[];
  final _received = <TrackPublication, Track>{};
  final _owners = <Track, String>{};
  EventsListener<RoomEvent>? _events;
  bool _isStopped = false;

  /// Whether a track may be sent or played.
  bool isWorkingOn(TrackPublication publication) => switch (publication.track) {
    final track? =>
      hasKeys &&
          (track is! LocalTrack || maySend) &&
          _gate.isOpen(track) &&
          _readable.isReadable(track) &&
          _hasRightKeys(track),
    null => false,
  };

  /// The person whose keys a received track is decrypted with, or [soundKeyOf] or
  /// [cameraKeyOf] them, or the name of the track if it has keys of its own. The media server can
  /// change its mind about who sends it, but that does not change this.
  String? ownerOf(TrackPublication publication) => _owners[publication.track];

  /// Checks that what arrives on every open track can be decrypted, and that pictures start.
  Future<void> checkReadable(Iterable<TrackPublication> publications) async {
    for (final publication in publications.toList()) {
      final track = publication.track;
      if (track is! RemoteTrack) continue;
      final mayStart =
          track.kind == TrackType.VIDEO &&
          !publication.muted &&
          _gate.isWaiting(track);
      if (!mayStart && !_gate.isOpen(track)) continue;
      final List<rtc.StatsReport> reports;
      try {
        reports = await track.receiver?.getStats() ?? const [];
      } catch (_) {
        continue; // The connection is being rebuilt.
      }
      // The track may have gone while we waited.
      if (!_gate.isWatching(track)) continue;
      if (!_gate.isOpen(track)) {
        if (_neverStarted.update(track, reports)) {
          final codec = codecFromReports(reports) ?? publication.mimeType;
          _noteStall(reports, codec, hasPlayed: false, isGivenUp: true);
          onUnreadable?.call(publication, codec, hasPlayed: false);
        }
        continue;
      }
      final before = isWorkingOn(publication);
      final stalls = _readable.timesStalled(track);
      _readable.update(track, reports, isMuted: publication.muted);
      final now = _readable.timesStalled(track);
      if (now > stalls && track.kind == TrackType.VIDEO) {
        final codec = codecFromReports(reports);
        final isGivenUp = now == _longStall;
        if (now == 1 || isGivenUp) {
          _noteStall(reports, codec, hasPlayed: true, isGivenUp: isGivenUp);
        }
        if (isGivenUp) onUnreadable?.call(publication, codec, hasPlayed: true);
      }
      if (isWorkingOn(publication) != before) onChanged?.call();
    }
  }

  static void _noteStall(
    List<rtc.StatsReport> reports,
    String? codec, {
    required bool hasPlayed,
    required bool isGivenUp,
  }) => debugLog.add(
    PictureStalled(
      reports
              .where((report) => report.type == 'inbound-rtp')
              .firstOrNull
              ?.values ??
          const {},
      format: ShareFormat.ofCodec(codec),
      hasPlayed: hasPlayed,
      isGivenUp: isGivenUp,
    ),
  );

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
      ..on<LocalTrackPublishedEvent>((event) => _watch(event))
      ..on<TrackSubscribedEvent>((event) => _receive(event))
      ..on<LocalTrackUnpublishedEvent>((event) {
        final track = event.publication.track;
        if (track == null) return;
        _gate.remove(track);
        final cryptor = _own.remove(track);
        _senders.removeWhere((_, sender) => sender == cryptor);
        unawaited(cryptor?.dispose());
      })
      ..on<TrackUnsubscribedEvent>((event) {
        final track = event.track;
        _close(track);
        final receiver = track.receiver?.receiverId;
        final cryptor = _incoming[receiver];
        if (cryptor == null || cryptor.track != track) return;
        cryptor.release();
        unawaited(cryptor.keys?.place(receiver!, null));
      });
  }

  Future<void> _receive(TrackSubscribedEvent event) async {
    final track = event.track;
    final receiver = track.receiver?.receiverId;
    final cryptor = _incoming[receiver];
    if (_isStopped || cryptor == null) return;
    // Only the newest track of a publication is ever opened and closed.
    if (_received[event.publication] case final old? when old != track) {
      _close(old);
    }
    // The server may never say that what this receiver carried before has ended.
    if (cryptor.track case final old? when old != track) _close(old);
    _received[event.publication] = track;
    var right = _keysFor(event);
    if (_newer.contains(receiver) && !_isPictureWatched(right?.name)) {
      right = null;
    }
    final owner = _owners[track] = right?.name ?? event.participant.identity;
    _gate.add(track);
    cryptor.release();
    cryptor.track = track;
    onChanged?.call();
    bool isCurrent() =>
        !_isStopped &&
        cryptor.track == track &&
        _incoming[receiver] == cryptor &&
        _received[event.publication] == track;

    if (keys != null) {
      final before = cryptor.keys;
      cryptor.keys = right?.keys;
      if (before != right?.keys) await before?.place(receiver!, null);
      if (right == null || !isCurrent()) return;
      final hadKeys = cryptor.hasHadKeys;
      cryptor.hasHadKeys = true;
      await right.keys.place(receiver!, owner);
      // Its last report was about someone else's keys, and the library does not repeat
      // it. So wait until something is decoded with these ones.
      if (hadKeys && !await _isDecoding(track, isCurrent)) return;
      if (!isCurrent()) return;
    }
    cryptor.onReport = (state) =>
        _onReport(event.publication, track, cryptor, state);
  }

  /// Stops playing a track for good.
  void _close(Track track) {
    track.mediaStreamTrack.enabled = false;
    _gate.remove(track);
    _readable.remove(track);
    _neverStarted.remove(track);
    _received.removeWhere((_, received) => received == track);
    _owners.remove(track);
    onClosed?.call(track);
  }

  /// Waits until [track] has decoded something that arrived after this was called.
  /// False if the track is no longer wanted.
  static Future<bool> _isDecoding(Track track, bool Function() isWanted) async {
    // What arrived before may still wait to be played.
    await Future<void>.delayed(const Duration(milliseconds: 500));
    num? before;
    while (isWanted()) {
      try {
        final now = decodedSoFar(await track.receiver?.getStats() ?? const []);
        if (before != null && now > before) return true;
        // It starts again from zero for a new stream.
        before = now;
      } catch (_) {
        // The connection is being rebuilt.
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    return false;
  }

  /// Puts decryption on a receiver before anything arrives. It stays there, also
  /// when the receiver carries another track later. Keys come once we know whose it is.
  Future<void> decrypt(rtc.RTCRtpReceiver receiver) async {
    if (_isStopped) throw StateError('The call has ended.');
    // A rebuilt connection uses the same names again. This one starts without keys.
    for (final keys in [
      ?keys,
      for (final own in _receivedWith.values) own.keys,
    ]) {
      await keys.place(receiver.receiverId, null);
    }
    final cryptor = _Cryptor(
      await rtc.frameCryptorFactory.createFrameCryptorForRtpReceiver(
        participantId: receiver.receiverId,
        receiver: receiver,
        algorithm: rtc.Algorithm.kAesGcm,
        keyProvider: keyProvider.keyProvider,
      ),
    );
    if (_incoming[receiver.receiverId] case final old?) {
      if (old.track case final track?) _close(track);
      old.release();
      _retired.add(old);
    }
    _incoming[receiver.receiverId] = cryptor;
    if (!await cryptor.start(0)) {
      throw StateError('The media library refused to decrypt.');
    }
  }

  /// Checks that every open track still uses an allowed codec.
  Future<void> checkCodecsAgain(Iterable<TrackPublication> publications) =>
      Future.wait(
        publications.where(isWorkingOn).map((publication) async {
          final track = publication.track!;
          if (!await _usesAllowedCodec(track)) _fail(publication, track);
        }),
      );

  /// Only the picture of a share that we watch may have a newer format.
  Future<bool> _usesAllowedCodec(Track track) async {
    final isWatched = _isPictureWatched(_owners[track]);
    try {
      final codec = await readCodec(track);
      return codec != null &&
          isAllowedCodec(
            codec,
            newer: isWatched ? ShareFormat.playedHere : const {},
          );
    } catch (_) {
      return false;
    }
  }

  /// Closes every track until its encryption is seen working again.
  void checkEverythingAgain() => _gate.clear();

  /// Call this before leaving starts to take the connection apart. A track that
  /// is only now being sent would lose its sender while encryption is attached,
  /// and the media library crashes on that. Without encryption it stays closed.
  /// What the others send is closed too, because the connection may take long to end.
  void stopAttaching() {
    _isStopped = true;
    _received.values.toList().forEach(_close);
  }

  /// Call this only once the connection is closed.
  Future<void> dispose() async {
    stopAttaching();
    // By now they could end the next call.
    onChanged = onSendingFailed = null;
    _gate.clear();
    // The provider takes no more keys once it is gone.
    await Future.wait([
      ?keys?.clear(),
      for (final own in _sentWith.values) own.keys.clear(),
      for (final own in _receivedWith.values) own.keys.clear(),
    ]);
    await _events?.dispose();
    for (final cryptor in {
      ..._senders.values,
      ..._own.values,
      ..._incoming.values,
      ..._retired,
    }) {
      await cryptor.dispose();
    }
    _senders.clear();
    _own.clear();
    _incoming.clear();
    _retired.clear();
    await keyProvider.keyProvider.dispose();
  }

  /// Puts encryption on a sender before it can send. On a slot without a key, the
  /// library drops everything, until [_open].
  Future<void> encrypt(
    rtc.RTCRtpSender sender,
    rtc.MediaStreamTrack track,
  ) async {
    if (_isStopped) throw StateError('The call has ended.');
    // The media library would crash.
    if (sender.track == null) throw StateError('The track is gone already.');
    final own = _sentWith.entries
        .where((one) => one.key.mediaStreamTrack.id == track.id)
        .firstOrNull
        ?.value;
    final known = _sounds
        .followedBy(_cameras.keys)
        .where((one) => one.mediaStreamTrack.id == track.id)
        .firstOrNull;
    final camera = _cameras[known];
    if (own == null &&
        this.keys != null &&
        track.kind != 'audio' &&
        camera == null) {
      throw StateError('A picture never goes out with the key of the call.');
    }
    if (camera != null) {
      // Such as for a backup codec that the media server asks for.
      final connection = (sender as RTCRtpSenderNative).peerConnectionId;
      if (camera.connection == connection) {
        throw StateError('Only one encryptor may use the key of a camera.');
      }
      camera.connection = connection;
    }
    final keys = own?.keys ?? this.keys;
    final place = _placeOf(own, known);
    final cryptor = _Cryptor(
      await rtc.frameCryptorFactory.createFrameCryptorForRtpSender(
        // With a test key, everyone uses the same one.
        participantId: place ?? '',
        sender: sender,
        algorithm: rtc.Algorithm.kAesGcm,
        keyProvider: keyProvider.keyProvider,
      ),
      keys: keys,
      place: place,
      onFailed: own?._onFailed ?? camera?.onFailed,
    );
    if (_senders[sender.senderId] case final old?) {
      old.release();
      _retired.add(old);
    }
    _senders[sender.senderId] = cryptor;
    if (!await cryptor.start(_noKey)) {
      throw StateError('The media library refused to encrypt.');
    }
    unawaited(_open(cryptor));
  }

  /// Lets a sender use the real key, after its first moment has been dropped. The
  /// library starts a closed microphone with a click of what it hears.
  Future<void> _open(_Cryptor cryptor) async {
    await cryptor.hasDropped;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    if (_isStopped || !_senders.containsValue(cryptor)) return;
    cryptor.mayStart = true;
    // Without a key yet, [_sendWith] starts it.
    final keys = cryptor.keys;
    final slot = keys == null ? 0 : keys.slot;
    if (slot == null) return;
    var isSet = false;
    try {
      isSet = await cryptor.start(slot);
    } catch (_) {
      // The track may have gone, and then this does not matter.
    }
    if (!isSet && _senders.containsValue(cryptor)) _failSending(cryptor);
  }

  /// Checks the encryption of what is now being sent.
  void _watch(LocalTrackPublishedEvent event) {
    final track = event.publication.track;
    if (_isStopped || track == null) return;
    _gate.add(track);
    final cryptor = _senders[track.sender?.senderId];
    if (cryptor == null) return _fail(event.publication, track);
    final previous = _own[track];
    _own[track] = cryptor;
    if (previous != null && previous != cryptor) {
      _senders.removeWhere((_, sender) => sender == previous);
      previous.release();
      _retired.add(previous);
    }
    cryptor.onReport = (state) =>
        _onReport(event.publication, track, cryptor, state);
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
      case rtc.FrameCryptorState.FrameCryptorStateMissingKey
          when publication is RemoteTrackPublication:
        // They may have a new key a moment before we do.
        _gate.pause(track);
        onChanged?.call();
      case rtc.FrameCryptorState.FrameCryptorStateMissingKey
          when !cryptor.hasWorked:
        // A late report from before it had the real key. Nothing is sent without one.
        break;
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
    if (publication is LocalTrackPublication) {
      _failSending(_own[track], _sentWith[track]?._onFailed);
    }
  }

  /// A track with keys of its own fails alone. Anything else ends the call.
  void _failSending(_Cryptor? cryptor, [void Function()? onFailed]) =>
      (onFailed ?? cryptor?.onFailed ?? onSendingFailed)?.call();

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

/// The picture from our camera.
class _OwnCamera {
  _OwnCamera(this.onFailed);

  final void Function() onFailed;

  /// The connection that has its encryptor. A rebuilt one gets a new one.
  String? connection;
}

/// Keys that some of our tracks are sent with, in place of those of the call.
class SentKeys {
  SentKeys._(this.name, this.keys, this._onFailed, this.sound);

  /// What such a track must be called.
  final String name;
  final MediaKeys keys;
  final void Function() _onFailed;

  /// The name of the sound that goes along, and of its key, if [keys] has that too.
  final String? sound;
  int? _slot;

  /// Whether the media library has switched to the key of [epoch].
  bool isUsing(int epoch) => _slot == MediaKeys.slotOf(epoch);
}

/// The library's encryption on one sender or receiver. It reports only changes, so
/// this remembers the last one.
class _Cryptor {
  _Cryptor(this._cryptor, {this.keys, this.place, this.onFailed}) {
    _cryptor.onFrameCryptorStateChanged = (_, state) {
      if (state == rtc.FrameCryptorState.FrameCryptorStateMissingKey &&
          !_dropped.isCompleted) {
        _dropped.complete();
      }
      hasWorked |= state == rtc.FrameCryptorState.FrameCryptorStateOk;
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

  /// Completes when the library has first dropped something for want of a key.
  Future<void> get hasDropped => _dropped.future;
  final _dropped = Completer<void>();

  /// Whether a sender may use the real key.
  bool mayStart = false;

  /// Whether it has ever encrypted or decrypted anything.
  bool hasWorked = false;

  /// What a receiver carries now.
  Track? track;

  /// Whether a receiver has had anyone's keys. [lastReport] can be about those.
  bool hasHadKeys = false;

  /// Whose keys it uses. A receiver gets others when it carries something else.
  MediaKeys? keys;

  /// The name of the key that a sender uses.
  final String? place;

  /// What to do when it can't encrypt, if that does not end the call.
  final void Function()? onFailed;

  /// Hears nothing more about the current track.
  void release() {
    _onReport = null;
    track = null;
  }

  /// Works with the keys in [slot] from now on. False if the library refuses.
  Future<bool> start(int slot) async {
    final isSet = await _cryptor.setKeyIndex(slot);
    return await _cryptor.setEnabled(true) && isSet;
  }

  Future<void> dispose() => _cryptor.dispose();
}

/// A slot that never gets a key. The call uses those before it.
const _noKey = 16;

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
      keyRingSize: _noKey + 1,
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
  // A picture in several sizes has a report for each, and one that is not sent has no codec.
  final id = reports
      .where((r) => r.type == 'outbound-rtp' || r.type == 'inbound-rtp')
      .map((r) => r.values['codecId'])
      .nonNulls
      .firstOrNull;
  return reports
          .where((r) => r.type == 'codec' && r.id == id)
          .firstOrNull
          ?.values['mimeType']
      as String?;
}
