import 'dart:async';
import 'dart:math';

import 'package:livekit_client/livekit_client.dart';

import 'call_access.dart';
import 'call_encryption.dart';
import 'call_room.dart';
import 'gated_tracks.dart';
import 'incoming_tracks.dart';
import 'whisper_agreement.dart';

/// Sends the sound of whispers, each on a track of its own.
///
/// Everything is connected and sending silence before a key is pressed, so that pressing
/// it waits for no server. See "How the sound travels" in `docs/whisper-keys.md`.
class WhisperSound {
  WhisperSound({
    required this._agreement,
    required Room room,
    required CallEncryption encryption,
    required String channelId,
    required this._openMicrophone,
    required this._access,
    required this._mayPublish,
    required this._isHeld,
    required this._onChanged,
  }) : _own = _Place(channelId)
         ..room = room
         ..encryption = encryption;

  /// How long to wait after sending failed. It doubles each time.
  static const _firstWait = Duration(seconds: 1);
  static const _longestWait = Duration(seconds: 30);

  final WhisperAgreement _agreement;
  final Future<GatedMicrophone> Function(bool Function() isAllowed)
  _openMicrophone;

  /// Asks the Null9 server for access to another channel.
  final Future<({String server, String token})> Function(String channelId)
  _access;

  /// Whether the media server takes sound from this person.
  final bool Function() _mayPublish;

  /// Whether the person holds this key down.
  final bool Function(String keyId) _isHeld;

  /// Runs when a track may start or must stop.
  final void Function() _onChanged;

  /// The connection of our own call.
  final _Place _own;

  /// Extra connections, by channel.
  final _others = <String, _Place>{};
  final _lines = <SentWhisper, _Line>{};
  final _waits = <SentWhisper, ({Duration wait, Timer timer})>{};
  bool _isClosed = false;

  /// Opening a microphone can change which device the others use, so they take turns.
  Future<void> _turn = Future.value();

  /// What carries whispers now.
  Iterable<GatedMicrophone> get tracks => [
    for (final line in _lines.values) ?line.track,
  ];

  /// Starts and ends tracks and connections to match the whispers. Whatever may not go
  /// on is silent when this returns.
  void update() {
    if (_isClosed) return;
    final wanted = {
      for (final plan in _agreement.plans)
        if (plan.whisper case final whisper? when _mayPublish()) whisper: plan,
    };
    for (final MapEntry(key: whisper, value: line) in _lines.entries.toList()) {
      if (!wanted.containsKey(whisper)) unawaited(_drop(line));
    }
    _waits.removeWhere((whisper, wait) {
      if (!whisper.isOver) return false;
      wait.timer.cancel();
      return true;
    });
    final channels = {
      for (final plan in _agreement.plans) plan.target.channelId,
    };
    for (final place in _others.values.toList()) {
      if (channels.contains(place.channelId) && _mayPublish()) continue;
      _others.remove(place.channelId);
      unawaited(_leave(place));
    }
    for (final MapEntry(key: whisper, value: plan) in wanted.entries) {
      // Being connected shows people there that they may be whispered to, so wait until
      // someone listens.
      if (whisper.listeners.isEmpty || _lines.containsKey(whisper)) continue;
      if (_waits[whisper]?.timer.isActive ?? false) continue;
      final channelId = plan.target.channelId;
      var place = _own;
      if (channelId != _own.channelId) {
        place = _others[channelId] ??= _connect(_Place(channelId));
      }
      if (!place.isReady) continue;
      final line = _lines[whisper] = _Line(whisper, place, plan.target.keyId);
      unawaited(_open(line));
    }
  }

  /// Whether what is said now goes out, or would do so with the key held down.
  bool isReady(SentWhisper? whisper) {
    final line = _lines[whisper];
    return line != null && _isReady(line);
  }

  /// Whether [whisper] goes out now.
  bool isOpen(SentWhisper? whisper) {
    final line = _lines[whisper];
    return line != null && _isOpen(line);
  }

  bool _isReady(_Line line) {
    final epoch = line.whisper.epoch;
    return !_isClosed &&
        !line.isClosed &&
        epoch != null &&
        _mayPublish() &&
        _agreement.mayWhisper(line.whisper) &&
        // Someone who was removed may still have the key from before.
        (line.keys?.isUsing(epoch) ?? false) &&
        (line.publication?.track == line.track) &&
        !(line.track?.muted ?? true) &&
        line.place.encryption!.isWorkingOn(line.publication!);
  }

  bool _isOpen(_Line line) => _isHeld(line.keyId) && _isReady(line);

  /// Closes every track that may not send.
  void silence() {
    for (final line in _lines.values) {
      if (!_isOpen(line)) line.track?.mediaStreamTrack.enabled = false;
    }
  }

  /// Opens every track that may send. Close everything else first.
  void open() {
    for (final line in _lines.values) {
      if (_isOpen(line)) line.track!.mediaStreamTrack.enabled = true;
    }
  }

  /// Runs [change] on each track, one after the other.
  Future<void> forEachTrack(
    Future<void> Function(GatedMicrophone track) change,
  ) => _inTurn(() async {
    for (final line in _lines.values.toList()) {
      final track = line.track;
      if (track == null || line.isClosed) continue;
      await change(track);
      // It can have been opened again after it ended.
      if (line.isClosed) await track.stop();
    }
  });

  Future<void> _inTurn(Future<void> Function() step) {
    final done = _turn.then((_) => step());
    _turn = done.catchError((_) {});
    return done;
  }

  Future<void> _open(_Line line) async {
    final _Line(:whisper, :place) = line;
    final keys = line.keys = place.encryption!.sendWhisper(
      whisper.keyName,
      onChanged: _onChanged,
      onFailed: () => _agreement.fail(whisper),
    );
    whisper.giveKeysTo(keys.keys);
    try {
      await _inTurn(() async {
        if (line.isClosed) return;
        final track = await _openMicrophone(() => _isOpen(line));
        line.track = track;
        if (line.isClosed) await track.stop();
      });
      final track = line.track;
      if (line.isClosed || track == null) return;
      place.encryption!.useFor(track, keys);
      await place.room!.localParticipant!.publishAudioTrack(
        track,
        publishOptions: AudioPublishOptions(
          name: whisper.keyName,
          encoding: const AudioEncoding(maxBitrate: 96000),
        ),
      );
      if (line.isClosed) return await _unpublish(line);
    } catch (_) {
      // Without a track nobody hears anything. Try again in a while.
      if (!line.isClosed) unawaited(_dropForNow(line));
      return;
    }
    _onChanged();
  }

  /// Call this when the media server lets go of one of our tracks, or mutes it. The
  /// server may do that to anything, so a new one has to wait.
  void lost(Track? track) {
    for (final line in _lines.values.toList()) {
      if (track != null && line.track == track) unawaited(_dropForNow(line));
    }
  }

  Future<void> _dropForNow(_Line line) {
    final whisper = line.whisper;
    final last = _waits[whisper]?.wait;
    final wait = last == null ? _firstWait : _longer(last);
    _waits[whisper]?.timer.cancel();
    _waits[whisper] = (wait: wait, timer: Timer(wait, update));
    return _drop(line);
  }

  static Duration _longer(Duration wait) =>
      wait * 2 < _longestWait ? wait * 2 : _longestWait;

  Future<void> _drop(_Line line) async {
    if (line.isClosed) return;
    line.isClosed = true;
    line.track?.mediaStreamTrack.enabled = false;
    if (_lines[line.whisper] == line) {
      _lines.remove(line.whisper);
      line.whisper.takeKeysBack();
    }
    _onChanged();
    await _unpublish(line);
  }

  Future<void> _unpublish(_Line line) async {
    final track = line.track;
    if (track == null) return;
    final sid = line.publication?.sid;
    try {
      await track.stop();
      final person = line.place.room?.localParticipant;
      if (sid != null) await person?.removePublishedTrack(sid);
      await line.keys?.keys.clear();
    } catch (_) {
      // The connection has gone, and the track with it.
    }
    line.place.encryption?.forgetTrack(track);
  }

  // Extra connections

  _Place _connect(_Place place) {
    place.isDone = _keepConnected(place);
    return place;
  }

  /// Stays connected until [_leave]. After each loss the server is asked for a new token,
  /// because it may have taken the permission away.
  Future<void> _keepConnected(_Place place) async {
    var wait = _firstWait;
    while (!place.isClosed) {
      final since = DateTime.now();
      try {
        await _connectOnce(place);
        if (!place.isClosed) await place.lost.future;
      } catch (_) {
        // It could not connect. The app shows that nobody there hears it.
      }
      await _takeApart(place);
      if (place.isClosed) return;
      if (DateTime.now().difference(since) > _longestWait) wait = _firstWait;
      place.wait = Completer();
      final timer = Timer(
        wait * (0.75 + Random().nextDouble() / 4),
        place.wake,
      );
      await place.wait!.future;
      timer.cancel();
      wait = _longer(wait);
    }
  }

  Future<void> _connectOnce(_Place place) async {
    place.lost = Completer();
    final (:server, :token) = await _access(place.channelId);
    final address = CallAccess.addressOf(server);
    if (place.isClosed) return;
    // Nothing ever gets a key under this name. Only whispers have keys here.
    final encryption = place.encryption = await CallEncryption.withKeyForEach(
      'nobody',
    );
    encryption
      ..onChanged = _onChanged
      ..onSendingFailed = place.lose;
    final room = place.room = callRoom(
      RoomOptions(encryption: E2EEOptions(keyProvider: encryption.keyProvider)),
      CallConnections(decrypt: encryption.decrypt, encrypt: encryption.encrypt),
    );
    await encryption.takeOver(room);
    void check() {
      unawaited(
        encryption.checkCodecsAgain([
          ...?room.localParticipant?.trackPublications.values,
        ]),
      );
      _onChanged();
    }

    place.events = room.createListener()
      ..on<LocalTrackPublishedEvent>((_) => check())
      ..on<LocalTrackUnpublishedEvent>((event) => lost(event.publication.track))
      ..on<TrackMutedEvent>((event) => lost(event.publication.track))
      ..on<RoomReconnectingEvent>((_) {
        encryption.checkEverythingAgain();
        _onChanged();
      })
      ..on<RoomReconnectedEvent>((_) => check())
      ..on<RoomDisconnectedEvent>((_) => place.lose());
    if (place.isClosed) return;
    await room.connect(address, token, connectOptions: callConnection);
    if (place.isClosed) return;
    place.isReady = true;
    update();
    _onChanged();
  }

  Future<void> _leave(_Place place) async {
    place
      ..isClosed = true
      ..lose()
      ..wake();
    await _takeApart(place);
    // It can still be connecting. The person may be about to enter that channel, where
    // two connections would push each other out.
    await place.isDone;
  }

  Future<void> _takeApart(_Place place) {
    final room = place.room;
    final encryption = place.encryption;
    final events = place.events;
    place.isReady = false;
    encryption?.stopAttaching();
    final lines = [
      for (final line in _lines.values.toList())
        if (line.place == place) _drop(line),
    ];
    if (room == null && encryption == null) return place.isApart;
    place
      ..room = null
      ..events = null
      ..encryption = null;
    return place.isApart = () async {
      try {
        // The connection may take long to end, and then nothing waits for the tracks.
        await Future.wait(lines).timeout(const Duration(seconds: 3));
      } catch (_) {
        // They are silent already.
      }
      await events?.dispose();
      await room?.disconnect();
      await encryption?.dispose();
      await room?.dispose();
    }();
  }

  /// Ends every whisper. Everything is silent when this returns, and gone when the future
  /// completes. The connection of our own call is not ours to end.
  Future<void> close() async {
    _isClosed = true;
    for (final wait in _waits.values) {
      wait.timer.cancel();
    }
    _waits.clear();
    final lines = _lines.values.toList();
    for (final line in lines) {
      line.track?.mediaStreamTrack.enabled = false;
    }
    final places = _others.values.toList();
    _others.clear();
    await Future.wait([
      for (final line in lines)
        if (line.place == _own) _drop(line),
      for (final place in places) _leave(place),
    ]);
  }
}

/// A channel that whispers go to, and the connection there.
class _Place {
  _Place(this.channelId);

  final String channelId;
  Room? room;
  CallEncryption? encryption;
  EventsListener<RoomEvent>? events;
  late bool isReady = room != null;
  bool isClosed = false;

  /// Completes when the connection has ended.
  var lost = Completer<void>();
  void lose() {
    if (!lost.isCompleted) lost.complete();
  }

  /// The pause before trying again.
  Completer<void>? wait;
  void wake() {
    if (!(wait?.isCompleted ?? true)) wait!.complete();
  }

  Future<void> isApart = Future.value();
  Future<void> isDone = Future.value();
}

/// One whisper on its way to one place.
class _Line {
  _Line(this.whisper, this.place, this.keyId);

  final SentWhisper whisper;
  final _Place place;
  final String keyId;
  SentWhisperKeys? keys;
  GatedMicrophone? track;
  bool isClosed = false;

  TrackPublication? get publication {
    final sent = place.room?.localParticipant?.trackPublications.values;
    return track == null
        ? null
        : sent?.where((one) => one.track == track).firstOrNull;
  }
}
