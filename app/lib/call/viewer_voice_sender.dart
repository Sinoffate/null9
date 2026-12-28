import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:livekit_client/livekit_client.dart';

import 'call_access.dart';
import 'call_encryption.dart';
import 'call_room.dart';
import 'call_service.dart';
import 'gated_tracks.dart';
import 'incoming_tracks.dart';
import 'own_share.dart';
import 'viewer_voice.dart';
import 'watch_agreement.dart';
import 'watching_shares.dart';

/// What the sender of the voice needs from the calls, which own the microphone.
abstract interface class VoiceSource {
  /// The channel of the call that this device is in, or on its way into.
  String? get callChannelId;

  /// Whether the microphone would be open for a call now. Without a call, nobody can be
  /// muted.
  bool get isMicrophoneOpen;

  /// Whether WebRTC's own noise removal belongs on the microphone now.
  bool get hasBuiltInNoiseRemoval;

  /// Asks the system for the microphone. Throws a [CallException] if there is none.
  Future<void> prepareVoice();

  /// Opens the microphone once more, beside the one of a call.
  Future<GatedMicrophone> openVoice(bool Function() isAllowed);

  /// Runs every two seconds while the voice is on. Gives why there is no microphone.
  Future<String?> lookAtVoiceMicrophone();

  /// Another microphone was opened or closed, or the voice was turned on or off.
  void voiceChanged();
}

/// Sends the microphone to those who watch, over a connection of its own. Its token allows
/// nothing else, and it has no key of the call or of the picture.
class ViewerVoiceSender implements ViewerVoice {
  ViewerVoiceSender({required this._watching, required this._source});

  static const _tryAgainAfter = Duration(seconds: 1);
  static const _longestBreak = Duration(seconds: 30);

  static const _notEncrypted =
      'Viewers can\'t hear you any more, because the encryption did not work.';
  static const _lostConnection =
      'Viewers can\'t hear you any more, because the connection was lost.';
  static const _mutedByOthers =
      'Viewers can\'t hear you any more, because the server muted you.';
  static const _otherCall =
      'Viewers can\'t hear you any more, because you joined the call of another channel.';

  final WatchingShares _watching;
  final VoiceSource _source;

  @override
  final ValueNotifier<ViewerVoiceState> state = ValueNotifier(
    const ViewerVoiceState(),
  );

  _Voice? _now;

  /// The connection itself, so that tests can look at it and break it.
  @visibleForTesting
  Room? get room => _now?.room;

  /// What is open for the viewers now.
  GatedMicrophone? get microphone => _now?.output?.track;

  bool get isOn => _now != null;

  /// People in a call have to see that a microphone near them goes to others too, and only
  /// those in the channel of the share can.
  bool _isElsewhere(SharedWatch keys) =>
      _source.callChannelId != null && _source.callChannelId != keys.channelId;

  @override
  bool get canTurnOn => switch (_watching.shared) {
    final keys? => keys.end == null && !_isElsewhere(keys),
    null => false,
  };

  @override
  Future<void> turnOn() async {
    if (_now != null) return;
    final keys = _watching.shared;
    if (keys == null || keys.end != null) {
      throw const CallException('You are not sharing anything now.');
    }
    if (_isElsewhere(keys)) {
      throw const CallException(
        'You are in the call of another channel. Leave it first.',
      );
    }
    final voice = _now = _Voice(keys);
    _show();
    _source.voiceChanged();
    try {
      await _source.prepareVoice();
    } on CallException {
      if (voice.isOver) return;
      turnOff();
      rethrow;
    }
    if (voice.isOver) return;
    voice.looks = Timer.periodic(
      const Duration(seconds: 2),
      (_) => unawaited(_look(voice)),
    );
    unawaited(_run(voice));
  }

  @override
  void turnOff([String? why]) {
    final voice = _now;
    if (voice == null) return;
    _now = null;
    voice.output?.close();
    voice.looks?.cancel();
    voice.giveUp?.cancel();
    voice.over.complete();
    voice.wake();
    state.value = ViewerVoiceState(notice: why);
    _source.voiceChanged();
  }

  /// The keys of what this device shares have changed. When the voice may not go out any
  /// more, it has stopped once this returns.
  void keysChanged() {
    final voice = _now;
    if (voice == null) {
      // What went wrong with an earlier share says nothing about the next one.
      if (_watching.shared == null) state.value = const ViewerVoiceState();
      return;
    }
    if (voice.keys.end != null || _watching.shared != voice.keys) {
      return turnOff();
    }
    voice.own?.update();
    if (voice.keys.isStarted) voice.wake();
    check();
  }

  /// Call this when the microphone was opened, closed or muted, or a call begins or ends.
  void check() {
    final voice = _now;
    if (voice == null) return;
    if (_isElsewhere(voice.keys)) return turnOff(_otherCall);
    voice.output?.check();
    _show();
  }

  Future<void> _look(_Voice voice) async {
    if (voice.isLooking) return;
    voice.isLooking = true;
    final problem = await _source.lookAtVoiceMicrophone();
    voice.isLooking = false;
    if (problem != null && _now == voice) turnOff(problem);
  }

  /// Call this before another microphone is opened with other options, which this one
  /// would undo. Call [followNoiseRemoval] after that.
  Future<void> pause() async => _now?.output?.pause();

  Future<void> followNoiseRemoval() async => _now?.output?.followNoiseRemoval();

  void _show() {
    final voice = _now;
    if (voice == null) return;
    final isOpen = voice.output?.isOpen ?? false;
    state.value = ViewerVoiceState(
      isOn: true,
      isReady: voice.output?.isReady ?? false,
      isOpen: isOpen,
    );
  }

  /// Connects, and again whenever the connection is lost, until it is turned off.
  Future<void> _run(_Voice voice) async {
    while (!voice.isOver) {
      voice.giveUp ??= Timer(_longestBreak, () {
        if (_now == voice) turnOff(_lostConnection);
      });
      if (!voice.keys.isStarted) {
        // The server only has a place for someone whose group it knows.
        await voice.nextWake;
        continue;
      }
      SharePlace? place;
      try {
        if (await _watching.askToSpeak(voice.keys.channelId)
            case final given?) {
          place = CallAccess.checked(given);
        }
      } on CallException catch (error) {
        if (_now == voice) turnOff(error.message);
        return;
      } on CallAccessException catch (error) {
        if (_now == voice) turnOff(error.message);
        return;
      }
      if (voice.isOver) return;
      if (place != null) await _connect(voice, place);
      if (voice.isOver) return;
      _show();
      await Future.any([
        Future<void>.delayed(_tryAgainAfter),
        voice.over.future,
      ]);
    }
  }

  /// Completes once the connection has ended.
  Future<void> _connect(_Voice voice, SharePlace place) async {
    final encryption = await CallEncryption.withKeyForEach('');
    final connections = CallConnections(
      decrypt: encryption.decrypt,
      encrypt: encryption.encrypt,
    );
    final room = callRoom(
      RoomOptions(
        encryption: E2EEOptions(keyProvider: encryption.keyProvider),
        stopLocalTrackOnUnpublish: false,
      ),
      connections,
    );
    final ended = Completer<void>();
    void end() {
      if (!ended.isCompleted) ended.complete();
    }

    final events = room.createListener();
    _VoiceOutput? output;
    void look() {
      if (voice.room != room) return;
      unawaited(
        encryption.checkCodecsAgain([
          ...?room.localParticipant?.trackPublications.values,
        ]),
      );
      check();
    }

    void stopUnencrypted() {
      // One of a connection that is gone has nothing to encrypt any more.
      if (voice.room != room || hasEnded(room)) return;
      if (_now == voice) turnOff(_notEncrypted);
    }

    try {
      encryption
        ..onChanged = check
        ..onSendingFailed = stopUnencrypted;
      await encryption.takeOver(room);
      events
        ..on<LocalTrackPublishedEvent>((_) => look())
        ..on<LocalTrackUnpublishedEvent>((event) {
          // The server let go of it.
          if (event.publication.track == output?.track) end();
        })
        ..on<TrackMutedEvent>((event) {
          // Whoever runs the server can mute it.
          final isOurs = event.publication.track == output?.track;
          if (isOurs && _now == voice) turnOff(_mutedByOthers);
        })
        ..on<RoomReconnectingEvent>((_) {
          // Every track is sent again on a new connection, so check them again.
          encryption.checkEverythingAgain();
          check();
        })
        ..on<RoomReconnectedEvent>((_) => look())
        ..on<RoomDisconnectedEvent>((_) => end());
      await room.connect(
        place.server,
        place.token,
        connectOptions: callConnection,
      );
      if (voice.isOver) return;
      voice.giveUp?.cancel();
      voice.giveUp = null;
      voice.room = room;
      late final OwnShare own;
      final sent = output = voice.output = _VoiceOutput(
        room: room,
        encryption: encryption,
        source: _source,
        maySend: () => _now == voice && voice.own == own && own.maySend,
        onChanged: () {
          check();
          _source.voiceChanged();
        },
        onFailed: end,
      );
      own = OwnShare(
        keys: voice.keys,
        encryption: encryption,
        picture: sent,
        track: WatchTrack.voice,
        onChanged: check,
        onFailed: stopUnencrypted,
      );
      voice.own = own;
      check();
      await Future.any([ended.future, voice.over.future]);
    } catch (_) {
      // What the kit says can hold the address or the token.
    } finally {
      end();
      final closed = output?.close();
      voice
        ..own = null
        ..output = null
        ..room = null;
      encryption.stopAttaching();
      await _briefly(closed);
      await _briefly(events.dispose());
      await _briefly(_takeApart(room, encryption));
    }
  }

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
}

/// From turning it on to turning it off.
class _Voice {
  _Voice(this.keys);

  final SharedWatch keys;
  final over = Completer<void>();
  bool get isOver => over.isCompleted;

  Room? room;
  OwnShare? own;
  _VoiceOutput? output;
  Timer? looks;
  Timer? giveUp;
  bool isLooking = false;

  Completer<void>? _wake;
  Future<void> get nextWake => (_wake ??= Completer<void>()).future;
  void wake() {
    _wake?.complete();
    _wake = null;
  }
}

/// The microphone on one connection.
class _VoiceOutput implements ShareOutput {
  _VoiceOutput({
    required this._room,
    required this._encryption,
    required this._source,
    required this._maySend,
    required this._onChanged,
    required this._onFailed,
  });

  final Room _room;
  final CallEncryption _encryption;
  final VoiceSource _source;
  final bool Function() _maySend;
  final void Function() _onChanged;
  final void Function() _onFailed;

  SentKeys? _keys;

  GatedMicrophone? get track => _track;
  GatedMicrophone? _track;
  bool _isClosed = false;

  /// Publishing and taking back take turns.
  Future<void> _turn = Future.value();

  /// Whether it is encrypted and may be sent.
  bool get isReady => switch (_track) {
    final track? => _mayPass(track),
    null => false,
  };

  bool get isOpen => isReady && _source.isMicrophoneOpen;

  bool _mayPass(GatedMicrophone track) =>
      !_isClosed &&
      track == _track &&
      _maySend() &&
      (_room.localParticipant?.trackPublications.values.any(
            (publication) =>
                publication.track == track &&
                _encryption.isWorkingOn(publication),
          ) ??
          false);

  void check() {
    final track = _track;
    if (track == null) return;
    final mayOpen = _mayPass(track) && _source.isMicrophoneOpen;
    if (track.mediaStreamTrack.enabled != mayOpen) {
      track.mediaStreamTrack.enabled = mayOpen;
    }
  }

  @override
  void use(SentKeys? keys) {
    // Nothing goes out under the old name any more.
    _track?.mediaStreamTrack.enabled = false;
    _keys = keys;
    unawaited(_renew());
  }

  Future<void> pause() => _inTurn(_takeBack).onError((_, _) {});

  Future<void> followNoiseRemoval() async {
    final track = _track;
    if (_isClosed || _keys == null) return;
    if (track?.hasBuiltInNoiseRemoval == _source.hasBuiltInNoiseRemoval) return;
    await _renew();
  }

  /// Starts a new track with the newest keys. Only the last call counts.
  Future<void> _renew() {
    final keys = _keys;
    return _inTurn(() async {
      await _takeBack();
      bool isOver() => _isClosed || _keys != keys;
      if (keys == null || isOver()) return;
      GatedMicrophone? opened;
      final track = opened = await _source.openVoice(
        () => opened != null && _mayPass(opened) && _source.isMicrophoneOpen,
      );
      if (isOver()) {
        await track.stop();
        return;
      }
      _track = track;
      _encryption.useFor(track, keys);
      await _room.localParticipant!.publishAudioTrack(
        track,
        publishOptions: AudioPublishOptions(
          name: keys.name,
          encoding: const AudioEncoding(maxBitrate: 96000),
        ),
      );
      _onChanged();
    }).onError((_, _) {
      if (!_isClosed) _onFailed();
    });
  }

  Future<void> _inTurn(Future<void> Function() step) {
    final done = _turn.then((_) => step());
    _turn = done.onError((_, _) {});
    return done;
  }

  Future<void> _takeBack() async {
    final track = _track;
    if (track == null) return;
    _track = null;
    track.mediaStreamTrack.enabled = false;
    final person = _room.localParticipant;
    final sid = person?.trackPublications.values
        .where((publication) => publication.track == track)
        .firstOrNull
        ?.sid;
    try {
      await track.stop();
      if (sid != null) await person?.removePublishedTrack(sid);
    } catch (_) {
      // The connection has gone, and the track with it.
    }
    _encryption.forgetTrack(track);
    _onChanged();
  }

  /// Nothing goes out any more when this returns, and all of it is gone when the future
  /// completes.
  Future<void> close() {
    if (_isClosed) return _turn;
    _isClosed = true;
    _track?.mediaStreamTrack.enabled = false;
    return _inTurn(_takeBack);
  }
}
