import 'dart:async';

import 'package:livekit_client/livekit_client.dart';

import 'call_access.dart';
import 'call_encryption.dart';
import 'call_room.dart';
import 'call_service.dart';
import 'incoming_tracks.dart';
import 'kept_streams.dart';
import 'received_shares.dart';
import 'watch_agreement.dart';

/// A connection to the media server of a call that this device is not in. It only
/// receives shares: its token allows nothing else, and it has no key of the call.
class WatchConnection implements ShareConnection {
  /// Connects at once, and again whenever it is lost, until [close]. [_askForPlace] gives
  /// null, or throws, when the server has no place for it right now. [_onChanged] runs
  /// when a picture may have come or gone, or the media server has something else.
  WatchConnection({required this._askForPlace, required this._onChanged}) {
    unawaited(_run());
  }

  /// The server cuts us off in the ordinary course of things, such as when we ask for the
  /// keys again. So this is nothing to tell the person about.
  static const _tryAgainAfter = Duration(seconds: 1);
  static const _longestWait = Duration(seconds: 10);

  final Future<SharePlace?> Function() _askForPlace;
  final void Function() _onChanged;

  ReceivedShares? _shares;
  List<Watch> _watches = const [];
  Room? _room;
  final _closing = Completer<void>();
  bool get _isClosed => _closing.isCompleted;

  /// The connection itself, so that tests can look at it and break it.
  Room? get room => _room;

  @override
  void update(Iterable<Watch> watches) {
    _watches = [...watches];
    _shares?.update(_watches);
  }

  @override
  VideoTrack? trackOf(Watch watch) => _shares?.trackOf(watch);

  @override
  bool isPaused(Watch watch) => _shares?.isPaused(watch) ?? false;

  @override
  bool hasSound(Watch watch) => _shares?.hasSound(watch) ?? false;

  @override
  bool hasTwoSizes(Watch watch) => _shares?.hasTwoSizes(watch) ?? false;

  @override
  bool canGoLight(Watch watch) => _shares?.canGoLight(watch) ?? false;

  @override
  void applySizes() => _shares?.applySizes();

  @override
  void applyVolumes() => _shares?.applyVolumes();

  @override
  KeptNow? keptOf(Watch watch) => _shares?.keptOf(watch);

  @override
  Future<void> close() async {
    if (_isClosed) return;
    _shares?.update(const []);
    _closing.complete();
  }

  Future<void> _run() async {
    var wait = _tryAgainAfter;
    while (!_isClosed) {
      SharePlace? place;
      try {
        if (await _askForPlace() case final given?) {
          place = CallAccess.checked(given);
        }
      } on CallException {
        // The keys say why, if this is for good.
      } on CallAccessException {
        // An address that we don't connect to.
      }
      if (_isClosed) return;
      final wasConnected = place != null && await _connect(place);
      if (_isClosed) return;
      wait = wasConnected ? _tryAgainAfter : wait * 2;
      if (wait > _longestWait) wait = _longestWait;
      await Future.any([Future<void>.delayed(wait), _closing.future]);
    }
  }

  /// Completes once the connection has ended. True if there was one.
  Future<bool> _connect(SharePlace place) async {
    final encryption = await CallEncryption.withKeyForEach('');
    final connections = CallConnections(
      decrypt: encryption.decrypt,
      encrypt: (_, _) async =>
          throw StateError('This connection only receives.'),
    );
    final room = callRoom(
      RoomOptions(encryption: E2EEOptions(keyProvider: encryption.keyProvider)),
      connections,
    );
    connections.isStereo = (track) => isShareSoundIn(room, track);
    connections.isWatched = (track) => encryption.isWatched(room, track);
    connections.setNewer = encryption.setNewer;
    final ended = Completer<void>();
    final events = room.createListener();
    Timer? checks;
    try {
      await encryption.takeOver(room);
      final shares = ReceivedShares(room, encryption);
      void look() {
        if (_shares != shares) return;
        shares.update(_watches);
        _onChanged();
      }

      encryption.onChanged = () {
        if (_shares != shares) return;
        shares.show();
        _onChanged();
      };
      events
        ..on<TrackPublishedEvent>((_) => look())
        ..on<TrackUnpublishedEvent>((_) => look())
        ..on<TrackSubscribedEvent>((_) {
          unawaited(encryption.checkCodecsAgain(shares.publications));
          look();
        })
        ..on<TrackUnsubscribedEvent>((_) => look())
        ..on<TrackMutedEvent>((_) => look())
        ..on<TrackUnmutedEvent>((_) => look())
        ..on<RoomReconnectingEvent>((_) {
          encryption.checkEverythingAgain();
          look();
        })
        ..on<RoomReconnectedEvent>((_) {
          look();
          shares.askAgain();
        })
        ..on<RoomDisconnectedEvent>((_) {
          if (!ended.isCompleted) ended.complete();
        });
      await room.connect(
        place.server,
        place.token,
        connectOptions: callConnection,
      );
      if (_isClosed) return true;
      _room = room;
      _shares = shares;
      look();
      checks = Timer.periodic(
        const Duration(seconds: 2),
        (_) => encryption.checkReadable(shares.publications),
      );
      await Future.any([ended.future, _closing.future]);
      return true;
    } catch (_) {
      // What the kit says can hold the address or the token.
      return false;
    } finally {
      checks?.cancel();
      _shares?.stop();
      _room = _shares = null;
      encryption.stopAttaching();
      if (!_isClosed) _onChanged();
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

  static Future<void> _briefly(Future<void> step) async {
    try {
      await step.timeout(const Duration(seconds: 3));
    } catch (_) {
      // It may still finish later. Nothing is shown any more.
    }
  }
}
