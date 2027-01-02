import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Widget;
import 'package:livekit_client/livekit_client.dart' hide StreamState;

import 'call_access.dart';
import 'call_encryption.dart';
import 'call_room.dart';
import 'call_service.dart';
import 'card_encoders.dart';
import 'cover.dart';
import 'covering_app.dart';
import 'gated_tracks.dart';
import 'incoming_tracks.dart';
import 'kit_share.dart';
import 'own_share.dart';
import 'phone_screen.dart';
import 'separate_share.dart';
import 'share_allowance.dart';
import 'share_connection.dart';
import 'share_part.dart';
import 'share_preview.dart';
import 'share_sound.dart';
import 'share_sound_sender.dart';
import 'share_support.dart';
import 'stream_details.dart';
import 'streaming.dart';
import 'watch_agreement.dart';
import 'watching_shares.dart';

/// Sends a stream over a connection of its own. The token for it allows a picture, its
/// sound if the person wants that, and nothing else. No key of a call ever gets near it:
/// both have those of its watch group.
class StreamSender implements Streaming {
  StreamSender({
    required this._watching,
    required this._support,
    required this._hasBuiltInNoiseRemoval,
    this._sharePart,
    CardEncoders? encoders,
    this.openScreen = GatedScreen.open,
  }) : _encoders = encoders ?? CardEncoders(_support, _sharePart);

  static const _tryAgainAfter = Duration(seconds: 1);

  /// How long to try to connect before the stream ends, as for [SeparateShare].
  static const _longestBreak = Duration(seconds: 30);

  final WatchingShares _watching;
  final ShareSupport _support;

  /// Whether the microphone uses the noise removal that is part of WebRTC, or would.
  final bool Function() _hasBuiltInNoiseRemoval;

  /// The program that captures under Wayland and for a graphics card, if the app comes with
  /// it.
  final String? _sharePart;
  final CardEncoders _encoders;

  final Future<GatedScreen?> Function(
    ScreenShareCaptureOptions options,
    bool Function() isAllowed,
  )
  openScreen;

  @override
  final ValueNotifier<StreamState> state = ValueNotifier(const StreamState());

  ShareLimits _limits = const ShareLimits();
  _Stream? _now;

  /// Set while this device is in a call, whose voice must not suffer.
  ShareAllowance? _allowance;

  /// The connection itself, so that tests can look at it and break it.
  @visibleForTesting
  Room? get room => _now?.room;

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
    if (_now != null) {
      throw const CallException('You are streaming already. Stop that first.');
    }
    if (_watching.isSharing) {
      throw const CallException(
        'You are sharing your screen already. Stop that first.',
      );
    }
    final stream = _now = _Stream(server, (
      frameRate: frameRate,
      width: width,
      height: height,
      maxKbps: maxKbps,
    ))..wantsSound = withSound;
    _isHeld = false;
    _watching.sharedPlace = placeOf(source);
    _setCover(null);
    _refresh();
    try {
      await _watching.prepare();
      if (stream.isOver) return;
      final hasChosen = _support.desktopOffers
          ? await _choose(stream, null, encoder, pickPart)
          : await _chooseOnCard(stream, source, encoder, pickPart) ??
                // The kit knows nothing of parts.
                switch (source.kind) {
                  _ when pickPart != null => throw const CallException(
                    noPartOfScreen,
                  ),
                  // And it can't tell what is open.
                  ShareKind.screen when _apps.isNotEmpty =>
                    throw const CallException(noCheckOfScreen),
                  _ => await _capture(stream, source),
                };
      if (stream.isOver) return;
      if (!hasChosen) return await _end(stream, null);
      final place = await server.begin();
      if (stream.isOver) return;
      stream.id = place.id;
      final keys = _watching.share(server.channelId, stream: place);
      if (keys == null) throw const CallException('Could not share that.');
      stream.keys = keys;
      if (stream.part case final part?) {
        stream.own = _ownShare(
          stream,
          stream.encryption!,
          _PartPicture(part),
          isWithSound: stream.wantsSound,
        );
      } else {
        // The kit takes the publication away with a lost connection, before we hear of it.
        unawaited(stream.track!.keepWhile(() => _run(stream, keys)));
      }
      // They can have ended before we knew of them.
      keysChanged();
    } catch (error) {
      if (stream.isOver) return;
      await _end(stream, null);
      if (error is CallException) rethrow;
      // What the kit says can hold the address or the token.
      throw const CallException('Could not share that.');
    }
  }

  @override
  Future<void> stop() async {
    if (_now case final stream?) await _end(stream, null);
  }

  @override
  Widget? get preview => switch (_now) {
    _Stream(:final part?) => part.preview,
    _Stream(:final track?) => previewOfScreen(track, _support),
    _ => null,
  };

  @override
  Stream<StreamDetails?>? measure({required Duration every}) {
    final stream = _now;
    if (stream == null) return null;
    if (stream.part case final part?) return part.measure();
    return measureStream(
      isMine: true,
      every: every,
      reports: () async => await stream.track?.sender?.getStats() ?? const [],
    );
  }

  @override
  Future<void> limit(ShareLimits limits) async {
    _limits = limits;
    _limitPart();
    await _now?.picture?.applyLimits();
  }

  /// How the voice of our call does, every few seconds. The stream makes room for it.
  void lookAtVoice({required Duration delay, required double loss}) {
    final stream = _now;
    final allowance = _allowance ??= ShareAllowance();
    if (stream == null) return allowance.rest(delay: delay, loss: loss);
    allowance.look(
      delay: delay,
      loss: loss,
      wanted: _wantedFor(stream, stream.source).bitrate ~/ 1000,
    );
    _limitPart();
  }

  /// The call is over, so there is no voice to make room for.
  void leftCall() {
    _allowance = null;
    _limitPart();
  }

  /// The keys of what this device shares or watches have changed. When the picture may not
  /// go out any more, it has stopped once this returns.
  void keysChanged() {
    final stream = _now;
    final keys = stream?.keys;
    if (stream == null || keys == null) return;
    stream.own?.update();
    stream.part?.fitViewers(keys.formats);
    if (keys.isStarted) stream.wake();
    if (keys.end case final end?) {
      unawaited(_end(stream, whyStreamEnded(end)));
    } else {
      _refresh();
    }
  }

  ShareEncoding _wantedFor(_Stream stream, PictureSize? source) =>
      _limits.apply(
        frameRate: stream.wish.frameRate,
        sourceHeight: source?.height,
        height: stream.linesOf(source),
        mostKbps: stream.wish.maxKbps,
        format: stream.part?.sentAs ?? ShareFormat.h264,
      );

  ShareEncoding _encodingFor(_Stream stream, PictureSize? size) {
    final source = size != null && _support.isPhone ? sideways(size) : size;
    final wanted = _wantedFor(stream, stream.source = source);
    return ShareEncoding(
      frameRate: wanted.frameRate,
      bitrate: switch (_allowance) {
        final allowance? => allowance.apply(wanted.bitrate ~/ 1000) * 1000,
        null => wanted.bitrate,
      },
      shrinkBy: wanted.shrinkBy,
    );
  }

  Future<bool> _capture(_Stream stream, ShareSource source) async {
    stream.window = source.kind == ShareKind.window ? source.id : null;
    final track = await openScreen(
      ScreenShareCaptureOptions(
        sourceId: source.id,
        maxFrameRate: _encodingFor(stream, null).frameRate.toDouble(),
      ),
      () => stream.mayShow && !_isPaused,
    );
    if (track == null) return false;
    if (stream.isOver) {
      await track.stop();
      return false;
    }
    stream.track = track;
    unawaited(
      track.endedByPhone?.then(
        (end) => _end(stream, whyScreenEnded(end, 'stream')),
      ),
    );
    return true;
  }

  // A program of its own

  /// Null if the kit has to capture [source].
  Future<bool?> _chooseOnCard(
    _Stream stream,
    ShareSource source,
    EncoderChoice encoder,
    PickPart? pickPart,
  ) async {
    final onCard = await _encoders.sourceFor(
      source,
      encoder,
      mustCheck: _apps.isNotEmpty,
    );
    if (stream.isOver) return false;
    if (onCard == null) return null;
    try {
      if (await _choose(stream, onCard, encoder, pickPart)) return true;
    } on CallException {
      return null; // The program did not start.
    }
    final part = stream.part;
    // Without a reason, the person stopped it, or there is nothing to share any more.
    if (stream.isOver || part == null || await part.ended == null) return false;
    if (stream.isOver) return false;
    stream.part = null;
    await stream.encryption?.dispose();
    stream.encryption = null;
    return stream.isOver ? false : null;
  }

  Future<bool> _choose(
    _Stream stream, [
    PartSource? source,
    EncoderChoice? encoder,
    PickPart? pickPart,
  ]) async {
    final SharePart part;
    try {
      part = await SharePart.start(_sharePart!);
    } on ProcessException {
      throw const CallException('Could not share that.');
    }
    if (stream.isOver) {
      await part.stop();
      return false;
    }
    final share = stream.part = SeparateShare(
      name: shareConnectionOf(_watching.identity!),
      part: part,
      askForPlace: () async => switch (await stream.server.askForPlace(
        withSound: stream.wantsSound,
      )) {
        final place? => CallAccess.checked(place),
        null => null,
      },
      onChanged: () {
        if (stream.isOver) return;
        _limitPart();
        _refresh();
      },
      canZoom: _encoders.canZoom,
      onNoSound: (why) {
        if (stream.isOver || !stream.wantsSound) return;
        stream
          ..wantsSound = false
          ..soundNotice = switch (why) {
            WhyNoSound.failed => withoutSound(ShareSoundAnswer.failed),
            WhyNoSound.isOurs => withoutSound(ShareSoundAnswer.isOurs),
            WhyNoSound.unknownWindow => withoutSound(
              ShareSoundAnswer.unknownWindow,
            ),
            WhyNoSound.notAllowed => _mayNotSpeak,
          };
      },
    );
    unawaited(
      share.ended.then((why) {
        // Then the kit can still do it.
        final isUnused = source != null && share.height == null;
        if (!isUnused) _end(stream, why);
      }),
    );
    // It only looks after the keys, which the program gets.
    final encryption = await CallEncryption.withKeyForEach('');
    if (stream.isOver) {
      await encryption.dispose();
      return false;
    }
    stream.encryption = encryption;
    return share.start(
      _partLimits(stream),
      source: source,
      encoder: encoder,
      withSound: stream.wantsSound,
      pickPart: pickPart,
      apps: _apps,
    );
  }

  PartLimits _partLimits(_Stream stream) {
    final encoding = _encodingFor(stream, stream.part?.size);
    final heights = [?stream.linesOf(stream.part?.size), ?_limits.maxHeight];
    return PartLimits.within(
      frameRate: encoding.frameRate,
      height: heights.isEmpty ? null : heights.reduce(min),
      kbps: encoding.bitrate ~/ 1000,
      // Once the voice has suffered, the second size is the first thing to go.
      hasLight: !(_allowance?.isCareful ?? false),
    );
  }

  void _limitPart() {
    final stream = _now;
    final part = stream?.part;
    if (stream == null || part?.height == null) return;
    part!.limit(_partLimits(stream));
  }

  // Our own connection

  OwnShare _ownShare(
    _Stream stream,
    CallEncryption encryption,
    ShareOutput picture, {
    bool isWithSound = false,
  }) {
    late final OwnShare own;
    return own = OwnShare(
      keys: stream.keys!,
      encryption: encryption,
      picture: picture,
      isWithSound: isWithSound,
      onChanged: _refresh,
      onFailed: () {
        // One of a connection that is gone has nothing to encrypt any more.
        if (stream.own == own) unawaited(_end(stream, _notEncrypted));
      },
    );
  }

  static const _mayNotSpeak =
      'You stream without sound now, because you may not send sound there.';

  static const _notEncrypted =
      'Your stream ended, because its encryption did not work.';

  /// Connects, and again whenever the connection is lost, until the stream is over.
  Future<void> _run(_Stream stream, SharedWatch keys) async {
    void giveUpLater() => stream.giveUp ??= Timer(
      _longestBreak,
      () => _end(stream, 'Your stream ended, because its connection was lost.'),
    );
    while (!stream.isOver) {
      giveUpLater();
      if (!keys.isStarted) {
        // The server only has a place for a stream whose group it knows.
        await stream.nextWake;
        continue;
      }
      SharePlace? place;
      try {
        if (await stream.server.askForPlace(withSound: stream.wantsSound)
            case final given?) {
          place = CallAccess.checked(given);
        }
      } on CallException catch (error) {
        return _end(stream, error.message);
      } on CallAccessException catch (error) {
        return _end(stream, error.message);
      }
      if (stream.isOver) return;
      if (place != null) await _connect(stream, place);
      if (stream.isOver) return;
      _refresh();
      await Future.any([
        Future<void>.delayed(_tryAgainAfter),
        stream.over.future,
      ]);
    }
  }

  /// Completes once the connection has ended.
  Future<void> _connect(_Stream stream, SharePlace place) async {
    final track = stream.track!;
    final encryption = await CallEncryption.withKeyForEach('');
    final connections = CallConnections(
      decrypt: encryption.decrypt,
      encrypt: encryption.encrypt,
    );
    final room = callRoom(
      RoomOptions(
        encryption: E2EEOptions(keyProvider: encryption.keyProvider),
        // The same picture goes out again after a new name or a new connection.
        stopLocalTrackOnUnpublish: false,
      ),
      connections,
    );
    final ended = Completer<void>();
    void end() {
      if (!ended.isCompleted) ended.complete();
    }

    final events = room.createListener();
    KitShare? picture;
    Timer? checks;
    void look() {
      if (stream.room != room) return;
      unawaited(
        encryption.checkCodecsAgain([
          ...?room.localParticipant?.trackPublications.values,
        ]),
      );
      _refresh();
    }

    try {
      encryption
        ..onChanged = _refresh
        ..onSendingFailed = () {
          // Without a connection nothing is sent, and nothing can be checked.
          if (stream.room != room || hasEnded(room)) return;
          unawaited(_end(stream, _notEncrypted));
        };
      await encryption.takeOver(room);
      events
        ..on<LocalTrackPublishedEvent>((_) => look())
        ..on<LocalTrackUnpublishedEvent>((event) {
          final track = event.publication.track;
          if (track is GatedShareSound) return stream.sound?.lost(track);
          // The server let go of it.
          if (picture?.didEnd(event.publication) != true) end();
        })
        ..on<TrackMutedEvent>((event) {
          // Whoever runs the server can mute it.
          stream.sound?.lost(event.publication.track);
        })
        ..on<RoomReconnectingEvent>((_) {
          // Every track is sent again on a new connection, so check them again.
          encryption.checkEverythingAgain();
          _refresh();
        })
        ..on<RoomReconnectedEvent>((_) => look())
        ..on<RoomDisconnectedEvent>((_) => end());
      await room.connect(
        place.server,
        place.token,
        connectOptions: callConnection,
      );
      if (stream.isOver) return;
      stream.giveUp?.cancel();
      stream.giveUp = null;
      stream.room = room;
      final sent = stream.picture = picture = KitShare(
        room: room,
        encryption: encryption,
        track: track,
        encodingFor: (source) => _encodingFor(stream, source),
        isOver: () => stream.isOver || ended.isCompleted,
        onFailed: end,
      );
      final own = stream.own = _ownShare(stream, encryption, sent);
      _refresh();
      if (stream.wantsSound) {
        unawaited(_startSound(stream, own, room, connections, encryption));
      }
      checks = Timer.periodic(
        const Duration(seconds: 2),
        (_) => sent.applyLimits(),
      );
      await Future.any([ended.future, stream.over.future]);
    } catch (_) {
      // What the kit says can hold the address or the token.
    } finally {
      checks?.cancel();
      track.mediaStreamTrack.enabled = false;
      end();
      final sound = stream.sound?.close();
      stream
        ..sound = null
        ..own = null
        ..picture = null
        ..room = null;
      encryption.stopAttaching();
      await _briefly(sound);
      await _briefly(events.dispose());
      await _briefly(_takeApart(room, encryption));
    }
  }

  /// Sends sound beside the picture. If that does not work, the stream goes on without it,
  /// and the person sees why.
  Future<void> _startSound(
    _Stream stream,
    OwnShare own,
    Room room,
    CallConnections connections,
    CallEncryption encryption,
  ) async {
    const stopped =
        'You stream without sound now, because sending it stopped working.';
    bool maySend() => _maySendSound(room);
    if (!maySend()) {
      // Not even once they may speak again: they were told that nobody hears it.
      stream
        ..wantsSound = false
        ..soundNotice = _mayNotSpeak;
      return _refresh();
    }
    late final ShareSoundSender sound;
    void fail(String why) {
      // With a new connection it starts again.
      if (stream.sound != sound || hasEnded(room)) return;
      stream
        ..sound = null
        ..wantsSound = false
        ..soundNotice = why;
      unawaited(sound.close());
      own.removeSound();
      _refresh();
    }

    sound = stream.sound = ShareSoundSender(
      room: room,
      connections: connections,
      encryption: encryption,
      maySend: () =>
          !stream.isOver &&
          stream.own == own &&
          own.maySendSound &&
          (_cover?.keepsSound ?? true) &&
          maySend(),
      hasBuiltInNoiseRemoval: _hasBuiltInNoiseRemoval,
      onChanged: _refresh,
      onFailed: () => fail(stopped),
    );
    try {
      await sound.start(window: stream.window);
    } on CallException catch (error) {
      return fail(error.message);
    }
    if (stream.sound != sound) return;
    stream.soundNotice = null;
    own.addSound(sound, onFailed: () => fail(stopped));
    _refresh();
  }

  static bool _maySendSound(Room room) =>
      room.localParticipant?.permissions.canPublishSources.any(
        (source) => source.name == 'SCREEN_SHARE_AUDIO',
      ) ??
      false;

  /// Call this before the microphone is opened again with other options, and then
  /// [followNoiseRemoval]. See [ShareSoundSender.pause].
  Future<void> pauseSound() async => _now?.sound?.pause();

  Future<void> followNoiseRemoval() async => _now?.sound?.followNoiseRemoval();

  /// Never takes the encryption away from a connection that is still open.
  static Future<void> _takeApart(Room room, CallEncryption encryption) async {
    await room.disconnect();
    await encryption.dispose();
    await room.dispose();
  }

  static Future<void> _briefly(Future<void>? step) async {
    try {
      await step?.timeout(const Duration(seconds: 3));
    } catch (_) {
      // It may still finish later. Nothing is sent any more.
    }
  }

  /// Ends [stream] and says why. Null if the person knows.
  Future<void> _end(_Stream stream, String? why) async {
    if (stream.isOver) return;
    final track = stream.track;
    track?.mediaStreamTrack.enabled = false;
    // The connection waits for it. Nothing goes out any more once this returns.
    unawaited(stream.sound?.close());
    stream.giveUp?.cancel();
    stream.over.complete();
    stream.wake();
    _now = null;
    stream.keys?.stop();
    state.value = StreamState(notice: why);
    await _briefly(track?.stop());
    if (stream.part case final part?) {
      // It has a key until then.
      await _briefly(part.stop());
      stream.own = null;
      await _briefly(stream.encryption?.dispose());
    }
  }

  /// Whether nothing of the screen may go out now. See [CallService.makeWay].
  bool get isHeld => _isHeld;
  var _isHeld = false;
  set isHeld(bool isHeld) {
    if (isHeld == _isHeld) return;
    _isHeld = isHeld;
    _refresh();
  }

  Cover? _cover;

  @override
  void cover(Cover? cover) {
    final stream = _now;
    if (stream == null || stream.part?.height == null && stream.track == null) {
      return;
    }
    _setCover(cover);
    stream.part?.cover(cover);
    _refresh();
  }

  void _setCover(Cover? cover) {
    _cover = cover;
    _restPointing();
  }

  /// Nobody points at a picture that viewers don't see.
  void _restPointing() => _watching.restPointing(
    rests: _cover != null || (_now?.part?.check.isHiding ?? false),
  );

  @override
  void zoom({required bool isOn}) {
    _now?.part?.zoom(isOn: isOn);
    _refresh();
  }

  List<CoveringApp> _apps = const [];

  @override
  void coverFor(List<CoveringApp> apps) {
    _apps = apps;
    _now?.part?.coverFor(apps);
  }

  @override
  void checkAgain() => _now?.part?.checkAgain();

  @override
  SharedPart? get sharedPart => _now?.part?.sharedPart;

  /// Whether the picture that the kit captures has to stay here.
  bool get _isPaused => _isHeld || _cover != null;

  /// Opens or closes the picture as its keys and its encryption say, then updates [state].
  void _refresh() {
    final stream = _now;
    if (stream == null) return;
    final isOut = stream.part?.isEncrypted ?? stream.mayShow;
    stream.track
      ?..mediaStreamTrack.enabled = isOut && !_isPaused
      ..isPaused = _isPaused;
    stream.sound?.check();
    if (stream.part case final part?) {
      _watching.dotArea = part.area;
      _restPointing();
    }
    final keys = stream.keys;
    final isConnected = stream.part != null || stream.room != null;
    final isLive = keys != null && keys.isStarted && isConnected;
    if (isLive) stream.wasLive = true;
    state.value = StreamState(
      phase: isLive
          ? StreamPhase.live
          : stream.wasLive
          ? StreamPhase.reconnecting
          : StreamPhase.starting,
      channelId: stream.server.channelId,
      streamId: stream.id,
      isEncrypted: isLive && (isOut || keys.viewers.isEmpty),
      encoder: _support.encodesOnCard
          ? stream.part?.encoder ?? ShareEncoder.processor
          : null,
      format: stream.part?.format,
      hasSound: stream.part == null
          ? stream.sound != null
          : stream.wantsSound && isLive,
      soundNotice: stream.soundNotice,
      isHeld: _isHeld,
      covering: _cover == null
          ? Covering.off
          : stream.part?.covering ?? Covering.stopped,
      zooming: stream.part?.zooming ?? Zooming.impossible,
      framing: stream.part?.framing ?? Framing.whole,
      check: stream.part?.check ?? ScreenCheck.none,
    );
  }
}

/// One stream, from choosing what to show to its end.
class _Stream {
  _Stream(this.server, this.wish);

  final StreamServer server;
  final ShareWish wish;
  final over = Completer<void>();
  bool get isOver => over.isCompleted;

  String? id;
  SharedWatch? keys;

  /// The size of the screen or window, once known.
  PictureSize? source;

  /// The most lines that the person wants of a picture of the size [source].
  int? linesOf(PictureSize? source) =>
      linesWithin(width: wish.width, height: wish.height, source: source);
  bool wasLive = false;

  /// The window whose sound goes along, or null for that of the whole computer.
  String? window;

  /// Whether the next connection should have sound.
  bool wantsSound = false;
  String? soundNotice;
  Timer? giveUp;

  // One of these two captures the screen.
  GatedScreen? track;
  SeparateShare? part;

  /// Only for [part]. A connection of our own brings its own.
  CallEncryption? encryption;

  // While there is a connection.
  Room? room;
  KitShare? picture;
  OwnShare? own;
  ShareSoundSender? sound;

  /// Whether the picture may leave this device now.
  bool get mayShow =>
      !isOver && (own?.maySend ?? false) && (picture?.isEncrypted ?? false);

  Completer<void>? _wake;
  Future<void> get nextWake => (_wake ??= Completer()).future;
  void wake() {
    _wake?.complete();
    _wake = null;
  }
}

/// What to tell someone whose stream ended. Null if they ended it.
String? whyStreamEnded(OwnShareEnd end) => switch (end) {
  OwnShareEnd.stopped || OwnShareEnd.over => null,
  OwnShareEnd.notInCall || OwnShareEnd.removed =>
    'Your stream ended, because you may not stream there any more.',
  OwnShareEnd.notPrivate =>
    'Your stream ended, because the server broke a rule that keeps it private.',
  // Only a terminal ends for want of an answer.
  OwnShareEnd.noAnswer ||
  OwnShareEnd.failed => 'Your stream ended, because it could not get its keys.',
};

/// A picture that a program of its own captures and sends, with its sound if it has any.
class _PartPicture implements ShareOutput {
  _PartPicture(this._share);

  final SeparateShare _share;

  @override
  void use(SentKeys? keys) => _share.use(keys?.keys, sound: keys?.sound);
}
