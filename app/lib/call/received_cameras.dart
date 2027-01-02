import 'dart:math';
import 'dart:ui' show Size;

import 'package:livekit_client/livekit_client.dart';

import 'call_encryption.dart';
import 'cameras.dart';
import 'overdue.dart';
import 'watch_allowance.dart';

/// Whether the media server announces [publication] as a camera. Only the key that opens it
/// says whose it is.
bool isCamera(TrackPublication publication) =>
    publication.name == CallEncryption.cameraTrack &&
    publication.source == TrackSource.camera;

/// The cameras of the others in one call. It receives those that are on screen, each no
/// larger than it is shown.
class ReceivedCameras {
  ReceivedCameras({
    required this._room,
    required this._encryption,
    required this._people,
    required this._isConnected,
    required this._mayLoad,
    required this._areHidden,
    required this._isOffScreen,
  });

  final Room _room;
  final CallEncryption _encryption;

  /// The ids of everyone who has the keys of the call.
  final Iterable<String> Function() _people;
  final bool Function() _isConnected;
  final bool Function() _mayLoad;
  final bool Function() _areHidden;

  /// Whether the app itself can't be seen, as on a phone whose screen is off.
  final bool Function() _isOffScreen;

  final _cameras = <String, _Received>{};
  final _hidden = <String>{};

  /// How large each picture stands on the screen, in its pixels. The same one can stand in
  /// several places.
  final _shown = <String, Map<Object, Size>>{};
  final _pauses = WatchAllowance();
  final _overdue = Overdue();
  Set<String> _failing = const {};

  /// Something may still become a [CameraSign.problem].
  bool get isWaiting => _overdue.isWaiting;

  void hide(String personId) => _hidden.add(personId);
  void show(String personId) => _hidden.remove(personId);

  /// Says how large the picture of someone is in one [place], or that it is not there any
  /// more.
  void place(String personId, Object place, Size? size) {
    final places = _shown.putIfAbsent(personId, () => {});
    size == null ? places.remove(place) : places[place] = size;
    if (places.isEmpty) _shown.remove(personId);
  }

  /// Asks for what is wanted now, and for nothing else. Call this after every change.
  void update(Duration now) {
    final people = {..._people()};
    final found = {
      for (final person in _room.remoteParticipants.values)
        // Nobody else has a key for it, so there would be nothing to see.
        if (people.contains(person.identity))
          for (final publication in person.videoTrackPublications)
            if (isCamera(publication) &&
                // It is on, but sends nothing now. So it looks as if it was off, and its
                // last picture doesn't stay.
                !publication.muted &&
                publication.encryptionType != EncryptionType.kNone)
              person.identity: publication,
    };
    // The kit calls a camera from before a rebuilt connection equal to the new one.
    _cameras.removeWhere(
      (id, camera) => !identical(found[id], camera.publication),
    );
    for (final MapEntry(key: id, value: publication) in found.entries) {
      _cameras.putIfAbsent(id, () => _Received(publication));
    }
    final paused = _paused();
    for (final MapEntry(key: id, value: camera) in _cameras.entries) {
      camera.isPaused = paused.contains(id);
      _ask(id, camera);
    }
    _failing = _overdue.update([
      if (_isConnected())
        for (final MapEntry(key: id, value: camera) in _cameras.entries)
          if (_isWanted(id) &&
              !camera.isPaused &&
              !camera.isHeldByServer &&
              !_encryption.isWorkingOn(camera.publication))
            id,
    ], now);
  }

  bool _isWanted(String id) =>
      _mayReceive(id) && !_isOffScreen() && (_shown[id]?.isNotEmpty ?? false);

  bool _mayReceive(String id) =>
      _mayLoad() && !_areHidden() && !_hidden.contains(id);

  void _ask(String id, _Received camera) {
    final publication = camera.publication;
    if (!_mayReceive(id)) {
      if (!camera.isAsked && !publication.subscribed) return;
      camera.isAsked = false;
      publication.unsubscribe().ignore();
      return;
    }
    final isWanted = _isWanted(id);
    // Whoever scrolls past someone soon comes back, so what is there stays, but rests.
    if (!camera.isAsked) {
      if (!isWanted) return;
      camera.isAsked = true;
      publication.subscribe().ignore();
    }
    // The kit takes neither of these before the picture is there.
    if (publication.track == null) return;
    if (!isWanted || camera.isPaused) {
      publication.disable().ignore();
      return;
    }
    publication.setVideoDimensions(sizeToAskFor(_shown[id]!.values)).ignore();
    publication.enable().ignore();
  }

  /// The media server is there again, and knows nothing of what we asked for.
  void askAgain() {
    for (final camera in _cameras.values) {
      camera.isAsked = false;
    }
  }

  /// The media server holds a camera back, or sends it again.
  void onHeld(TrackPublication publication, {required bool isHeld}) {
    for (final camera in _cameras.values) {
      if (camera.publication == publication) camera.isHeldByServer = isHeld;
    }
  }

  /// The smallest pictures wait first.
  Set<String> _paused() {
    double area(String id) =>
        _shown[id]!.values.map((size) => size.width * size.height).reduce(max);
    final wanted = [..._cameras.keys.where(_isWanted)]
      ..sort((a, b) => area(a).compareTo(area(b)));
    return {...wanted.take(_pauses.paused)};
  }

  /// Takes in how the voices of the call do. See [WatchAllowance.look]. Answers whether
  /// cameras are to make room for them, before anything else does.
  bool lookAtVoice({
    required Duration now,
    required Duration? delay,
    required int received,
    required int lost,
  }) {
    final wanted = _cameras.keys.where(_isWanted).length;
    _pauses.look(
      now: now,
      delay: delay,
      received: received,
      lost: lost,
      pictures: wanted,
    );
    return _pauses.isBad && _pauses.paused < wanted;
  }

  Iterable<String> get people => _cameras.keys;

  /// How the camera of someone in [people] stands.
  CameraSign signOf(String id) {
    final camera = _cameras[id]!;
    if (_areHidden() || _hidden.contains(id)) return CameraSign.hidden;
    if (!_mayLoad()) return CameraSign.notLoaded;
    if (!_isConnected()) return CameraSign.reconnecting;
    if (camera.isPaused || camera.isHeldByServer) return CameraSign.paused;
    if (_encryption.isWorkingOn(camera.publication)) return CameraSign.shown;
    return _failing.contains(id) ? CameraSign.problem : CameraSign.checking;
  }

  /// The picture of someone, if it may be seen.
  VideoTrack? trackOf(String id) {
    final track = _cameras[id]?.publication.track;
    return track is VideoTrack && signOf(id) == CameraSign.shown ? track : null;
  }

  /// Whether what arrives on [publication] may be opened, once its encryption works.
  bool mayOpen(TrackPublication publication) => _cameras.entries.any(
    (one) =>
        one.value.publication == publication &&
        _isWanted(one.key) &&
        !one.value.isPaused,
  );
}

class _Received {
  _Received(this.publication);

  final RemoteTrackPublication<RemoteVideoTrack> publication;
  bool isAsked = false;
  bool isPaused = false;
  bool isHeldByServer = false;
}

/// The size to ask the media server for. It has only a few sizes of each camera, so asking
/// for each pixel more would change nothing.
VideoDimensions sizeToAskFor(Iterable<Size> places) {
  final height = places
      // A picture never fills more than fits a screen's shape.
      .map((size) => min(size.height, size.width * 9 / 16))
      .reduce(max);
  final lines = const [
    180,
    360,
    720,
    1080,
  ].firstWhere((one) => height <= one * 1.25, orElse: () => 2160);
  return VideoDimensions(lines * 16 ~/ 9, lines);
}
