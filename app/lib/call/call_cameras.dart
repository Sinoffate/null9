import 'dart:async';
import 'dart:io';

import 'package:camera_background/camera_background.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
// The kit makes streams only for what it opened itself.
// ignore: implementation_imports
import 'package:flutter_webrtc/src/native/media_stream_impl.dart';
import 'package:livekit_client/livekit_client.dart';

import 'call_encryption.dart';
import 'call_service.dart';
import 'camera_access.dart';
import 'cameras.dart';
import 'gated_tracks.dart';
import 'overdue.dart';
import 'received_cameras.dart';

/// The call, as far as cameras need it.
class CameraCall {
  const CameraCall({
    required this.room,
    required this.encryption,
    required this.me,
    required this.people,
    required this.isConnected,
  });

  final Room room;
  final CallEncryption encryption;

  /// The [CallPerson.id] of this person.
  final String me;

  /// The ids of everyone who has the keys of the call.
  final Iterable<String> Function() people;

  /// Whether both the connection and the keys are there.
  final bool Function() isConnected;
}

/// Sends the camera of this person into a call, and receives those of the others. See
/// "Cameras" in `docs/call-keys.md`.
class CallCameras extends ChangeNotifier
    with WidgetsBindingObserver
    implements Cameras {
  CallCameras({
    this.openCamera = GatedCamera.open,
    this.hasBackgrounds = false,
    this._stopsOffScreen = false,
  }) {
    WidgetsBinding.instance.addObserver(this);
  }

  final Future<GatedCamera> Function(
    CameraCaptureOptions options,
    Behind behind,
  )
  openCamera;

  @override
  final bool hasBackgrounds;

  /// Whether the camera goes off when the app leaves the screen, as on a phone.
  final bool _stopsOffScreen;

  /// Whether nothing of the app can be seen. The cameras of the others then rest.
  bool _isOffScreen = false;

  final _clock = Stopwatch()..start();
  CameraCall? _call;
  ReceivedCameras? _received;

  /// What is being sent, or is about to be.
  _OwnCamera? _own;
  final _overdue = Overdue();
  var _isOverdue = false;

  /// Publishing and taking back take turns, so that one key never goes out twice.
  Future<void> _turn = Future.value();
  final _previews = <_OwnCamera>{};

  CameraEnd? _ended;
  List<CallCamera> _all = const [];

  /// Runs when something may open, or must close. It has to call [refresh].
  void Function()? onChanged;

  void _change() => onChanged == null ? refresh() : onChanged!();

  /// Follows a call, or none. The camera is off in every new one. Nothing is sent any more
  /// when this returns, and the device is off once it completes.
  Future<void> useCall(CameraCall? call) {
    final own = _own;
    unawaited(_takeBack());
    // Nothing of the last call may hold up this one, which has other keys.
    _turn = Future.value();
    _ended = null;
    _overdue.clear();
    _call = call;
    _received = call == null
        ? null
        : ReceivedCameras(
            room: call.room,
            encryption: call.encryption,
            people: () => call.people().where((id) => id != call.me),
            isConnected: call.isConnected,
            mayLoad: () => _mayLoad,
            areHidden: () => _areHidden,
            isOffScreen: () => _isOffScreen,
          );
    _change();
    return own?.stop() ?? Future.value();
  }

  @override
  bool get mayUse {
    final may = _call?.room.localParticipant?.permissions;
    return may != null &&
        may.canPublish &&
        // An empty list stands for every source.
        (may.canPublishSources.isEmpty ||
            may.canPublishSources.any((source) => source.name == 'CAMERA'));
  }

  @override
  bool get isOn => _own != null;

  @override
  CameraDevice? get device => _own?.device;

  @override
  BackgroundState get background =>
      _own?.background?.value ?? BackgroundState.runs;

  @override
  void tryBackgroundAgain() => _own?.tryBackgroundAgain();

  @override
  CameraEnd? get ended => _ended;

  @override
  List<CallCamera> get all => _all;

  /// Whether one of our own cameras may carry something. It has no say in encryption.
  bool mayOpen(TrackPublication publication) => switch (publication.track) {
    GatedCamera() && final track => track == _own?.track && mayUse,
    _ => _received?.mayOpen(publication) ?? false,
  };

  /// Call this whenever anything about the call has changed.
  void refresh() {
    final call = _call;
    if (_own != null && !mayUse) {
      _ended = CameraEnd.notAllowed;
      unawaited(_takeBack(isQuiet: true));
    }
    final own = _own;
    _received?.update(_clock.elapsed);
    final now = background;
    final isSending =
        own != null &&
        call != null &&
        call.encryption.hasKeys &&
        _isSending(own.track);
    _isOverdue = _overdue.update([
      if (own != null &&
          !isSending &&
          now == BackgroundState.runs &&
          (call?.isConnected() ?? false))
        '',
    ], _clock.elapsed).isNotEmpty;
    final all = [
      if (own != null && call != null)
        CallCamera(
          personId: call.me,
          isMine: true,
          sign: !call.isConnected()
              ? CameraSign.reconnecting
              : now != BackgroundState.runs
              ? CameraSign.heldBack
              : isSending
              ? CameraSign.shown
              : _isOverdue
              ? CameraSign.problem
              : CameraSign.checking,
        ),
      if (_received case final received?)
        for (final id in received.people)
          CallCamera(personId: id, isMine: false, sign: received.signOf(id)),
    ];
    final tracks = [
      own?.track,
      for (final id in _received?.people ?? const <String>[])
        _received?.trackOf(id)?.mediaStreamTrack.id,
    ];
    final may = mayUse;
    if (listEquals(all, _all) &&
        listEquals(tracks, _tracks) &&
        may == _couldUse &&
        now == _backgroundBefore &&
        _ended == _endedBefore) {
      return;
    }
    _all = List.unmodifiable(all);
    _tracks = tracks;
    _couldUse = may;
    _backgroundBefore = now;
    _endedBefore = _ended;
    notifyListeners();
  }

  // What the listeners know.
  List<Object?> _tracks = const [];
  bool _couldUse = false;
  BackgroundState _backgroundBefore = BackgroundState.runs;
  CameraEnd? _endedBefore;

  bool _isSending(LocalTrack track) {
    final call = _call;
    return call?.room.localParticipant?.videoTrackPublications.any(
          (publication) =>
              publication.track == track &&
              call.encryption.isWorkingOn(publication),
        ) ??
        false;
  }

  /// Call this every few seconds during a call. See [ReceivedCameras.lookAtVoice].
  bool lookAtVoice({
    required Duration? delay,
    required int received,
    required int lost,
  }) {
    final mustWait =
        _received?.lookAtVoice(
          now: _clock.elapsed,
          delay: delay,
          received: received,
          lost: lost,
        ) ??
        false;
    unawaited(_lookAtOwn());
    _change();
    return mustWait;
  }

  /// Notices that the camera gives nothing any more. The media library does not say so.
  Future<void> _lookAtOwn() async {
    final own = _own;
    final sender = own?.track.sender;
    if (own == null || sender == null) return;
    num? frames = own.track.background?.seen;
    try {
      // Nothing is sent while the background doesn't run, and the camera works all the same.
      frames ??=
          (await sender.getStats())
                  .where((report) => report.type == 'media-source')
                  .firstOrNull
                  ?.values['frames']
              as num?;
    } catch (_) {
      return; // The connection is being rebuilt.
    }
    if (_own != own || frames == null) return;
    own.quietLooks = frames == own.frames ? own.quietLooks + 1 : 0;
    own.frames = frames;
    if (own.quietLooks >= _quietLooks) _end(CameraEnd.stopped);
  }

  static const _quietLooks = 3;

  /// The media server, the kit or the device let go of something that we sent.
  void lost(Track? track) {
    if (track != null && track == _own?.track) {
      _end(mayUse ? CameraEnd.stopped : CameraEnd.notAllowed);
    }
  }

  /// Our own camera is muted while what is behind the person doesn't run. Otherwise it was
  /// the media server.
  void onMuted(Track? track) {
    if (track is GatedCamera && !track.isMutedByOthers) return;
    lost(track);
  }

  void onHeld(TrackPublication publication, {required bool isHeld}) {
    _received?.onHeld(publication, isHeld: isHeld);
    _change();
  }

  void askAgain() {
    _received?.askAgain();
    _change();
  }

  /// Turns it off without the person having asked for that.
  void _end(CameraEnd why) {
    if (_own == null) return;
    _ended = why;
    unawaited(_takeBack());
    _change();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final wasOffScreen = _isOffScreen;
    _isOffScreen = isOffScreen(state);
    if (_isOffScreen != wasOffScreen) _change();
    if (!_isOffScreen || !_stopsOffScreen) return;
    _end(CameraEnd.leftScreen);
    for (final preview in _previews.toList()) {
      unawaited(preview.close());
    }
  }

  // The person's own camera

  @override
  Future<List<CameraDevice>> devices() async => [
    for (final device in await Hardware.instance.videoInputs())
      CameraDevice(id: device.deviceId, name: device.label),
  ];

  @override
  Future<CameraPreview> open({
    CameraDevice? device,
    CameraQuality quality = CameraQuality.normal,
    Behind behind = Behind.asItIs,
  }) async {
    // Many systems open a camera only once.
    if (_own case final own? when device != null && device == own.device) {
      if (own.track.background case final background?) {
        return _look(own, background, behind);
      }
    }
    final wanted = quality.within(maxHeight);
    final GatedCamera track;
    try {
      track = await openCamera(
        CameraCaptureOptions(
          deviceId: device?.id,
          params: VideoParameters(
            dimensions: VideoDimensions(wanted.width, wanted.height),
          ),
        ),
        behind,
      );
    } catch (error) {
      final problem = isCameraBlocked(error)
          ? CameraProblem.blocked
          : (await devices()).isEmpty
          ? CameraProblem.missing
          : CameraProblem.noPicture;
      throw CameraException(switch (problem) {
        CameraProblem.blocked => 'Null9 may not use the camera.',
        CameraProblem.missing => 'No camera found.',
        CameraProblem.noPicture =>
          'Could not use the camera. Another app may be using it.',
      }, problem);
    }
    final own = _OwnCamera(track, device, wanted, onClosed: _previews.remove);
    _previews.add(own);
    try {
      await own.start();
    } catch (_) {
      await own.close();
      throw const CameraException(
        'Could not show the camera.',
        CameraProblem.noPicture,
      );
    }
    return own;
  }

  Future<CameraPreview> _look(
    _OwnCamera own,
    CameraBackground background,
    Behind behind,
  ) async {
    const problem = CameraException(
      'Could not show the camera.',
      CameraProblem.noPicture,
    );
    final look = background.look(behind);
    if (look == null) throw problem;
    final shown = _Look(own, look);
    try {
      await shown.start();
    } catch (_) {
      await shown.close();
      throw problem;
    }
    return shown;
  }

  @override
  Future<void> turnOn(CameraPreview preview) async {
    final call = _call;
    if (preview is _Look) {
      final mayGoOn = call != null && mayUse && _own == preview.own;
      if (mayGoOn) preview.look.use();
      await preview.close();
      if (mayGoOn) return;
      throw const CallException('Your camera is off by now. Turn it on again.');
    }
    final own = preview as _OwnCamera;
    if (call == null || !mayUse) {
      await own.close();
      throw const CallException('You may not use a camera here.');
    }
    if (own.isSent || !_previews.remove(own)) return;
    // Closed until its encryption works.
    own.isSent = true;
    own.track.send(
      () => _own == own && mayUse && _call == call && _isSending(own.track),
    );
    final before = _own;
    _own = own;
    _ended = null;
    own.background?.addListener(() => _onBackground(own));
    _change();
    Object? problem;
    await _inTurn(() async {
      if (before != null) await _unpublish(call, before);
      if (_own != own) return _unpublish(call, own);
      try {
        await _publish(call, own);
      } catch (error) {
        problem = error;
      }
      if (_own != own || problem != null) await _unpublish(call, own);
    });
    if (problem == null || _own != own) return;
    _own = null;
    _ended = null;
    _change();
    throw const CallException('Could not turn on the camera. Try again.');
  }

  void _onBackground(_OwnCamera own) {
    if (_own != own) return;
    unawaited(_hold(own));
    _change();
  }

  /// Tells the others that there is no picture, and when there is one again. The guard holds
  /// the pictures back by itself, and doesn't wait for this.
  Future<void> _hold(_OwnCamera own) async {
    bool isWrong() =>
        _own == own &&
        own.isPublished &&
        own.track.muted != (background != BackgroundState.runs);
    if (own.isTelling) return;
    own.isTelling = true;
    try {
      while (isWrong()) {
        own.track.muted
            ? await own.track.unmuteByPerson()
            : await own.track.muteByPerson();
      }
    } catch (_) {
      // The connection is being rebuilt. The next change tells them.
    } finally {
      own.isTelling = false;
    }
  }

  Future<void> _publish(CameraCall call, _OwnCamera own) async {
    final track = own.track;
    // The kit works out the smaller sizes from this.
    track.currentOptions = CameraCaptureOptions(
      params: VideoParameters(dimensions: own.size),
    );
    call.encryption.useForCamera(
      track,
      onFailed: () {
        if (_own == own) _end(CameraEnd.failed);
      },
    );
    await call.room.localParticipant!.publishVideoTrack(
      track,
      publishOptions: optionsFor(own.quality),
    );
    final codec = track.lastPublishOptions?.videoCodec;
    // The media server has a say in the codec, and with some of them the kit turns dynacast
    // on. See [CallEncryption.useForCamera].
    if (codec != 'vp8' || call.room.roomOptions.dynacast) {
      throw StateError('The media server wants another codec.');
    }
    own.isPublished = true;
    unawaited(_hold(own));
  }

  /// How to send a camera: in two or three sizes, so that nobody receives more than they
  /// show.
  @visibleForTesting
  static VideoPublishOptions optionsFor(CameraQuality quality) =>
      VideoPublishOptions(
        name: CallEncryption.cameraTrack,
        videoCodec: 'vp8',
        simulcast: true,
        backupVideoCodec: const BackupVideoCodec(enabled: false),
        videoEncoding: VideoEncoding(
          maxFramerate: 30,
          maxBitrate: quality.kbps * 1000,
        ),
        videoSimulcastLayers: const [
          VideoParameters(
            dimensions: VideoDimensions(320, 180),
            // A slow connection makes the picture less smooth or less sharp, but first of
            // all it leaves the voice alone. WebRTC takes this for all sizes from the
            // smallest one, and refuses to send a camera with it on another.
            encoding: VideoEncoding(
              maxFramerate: 15,
              maxBitrate: 120000,
              bitratePriority: Priority.veryLow,
              networkPriority: Priority.veryLow,
            ),
          ),
          VideoParameters(
            dimensions: VideoDimensions(640, 360),
            encoding: VideoEncoding(maxFramerate: 25, maxBitrate: 400000),
          ),
        ],
      );

  @override
  Future<void> turnOff([CameraEnd? why]) async {
    if (why != null && _own == null) return;
    _ended = why;
    await _takeBack();
  }

  /// Nothing is sent any more when this returns, and the device is off soon after.
  Future<void> _takeBack({bool isQuiet = false}) {
    final own = _own;
    final call = _call;
    if (own == null || call == null) return Future.value();
    _own = null;
    own.track.mediaStreamTrack.enabled = false;
    final stopped = own.stop();
    if (!isQuiet) _change();
    return _inTurn(() async {
      await stopped;
      await _unpublish(call, own);
    });
  }

  Future<void> _unpublish(CameraCall call, _OwnCamera own) async {
    final person = call.room.localParticipant;
    final sid = person?.trackPublications.values
        .where((publication) => publication.track == own.track)
        .firstOrNull
        ?.sid;
    await own.stop();
    try {
      if (sid != null) await person?.removePublishedTrack(sid);
    } catch (_) {
      // The connection has gone, and the track with it.
    }
    call.encryption.forgetTrack(own.track);
  }

  Future<void> _inTurn(Future<void> Function() step) {
    final done = _turn.then((_) => step());
    _turn = done.catchError((_) {});
    return done;
  }

  @override
  Future<void> turnAround() async => await _own?.turnAround();

  // Those of the others

  @override
  int? maxHeight;

  @override
  bool get areHidden => _areHidden;
  bool _areHidden = false;
  @override
  set areHidden(bool areHidden) {
    if (areHidden == _areHidden) return;
    _areHidden = areHidden;
    _change();
  }

  @override
  bool get mayLoad => _mayLoad;
  bool _mayLoad = true;
  @override
  set mayLoad(bool mayLoad) {
    if (mayLoad == _mayLoad) return;
    _mayLoad = mayLoad;
    _change();
  }

  @override
  void hide(String personId) {
    _received?.hide(personId);
    _change();
  }

  @override
  void show(String personId) {
    _received?.show(personId);
    _change();
  }

  @override
  Widget pictureOf(String personId) => _Picture(this, personId);

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}

/// A picture of this person's camera on their own screen.
abstract class _Shown implements CameraPreview {
  final _renderer = rtc.RTCVideoRenderer();

  rtc.MediaStream get _stream;

  @override
  final hasPicture = ValueNotifier(false);

  Future<void> start() async {
    await _renderer.initialize();
    _renderer
      ..onResize = _look
      ..onFirstFrameRendered = _look
      ..srcObject = _stream;
  }

  void _look() => hasPicture.value = _renderer.videoWidth > 0;

  @override
  Widget get picture => rtc.RTCVideoView(_renderer, mirror: isMirrored);

  void _letGo() {
    _renderer.onResize = _renderer.onFirstFrameRendered = null;
    _renderer.srcObject = null;
    _renderer.dispose().ignore();
  }
}

/// This person's camera, from the moment that they see it.
class _OwnCamera extends _Shown {
  _OwnCamera(this.track, this.device, this.quality, {required this._onClosed});

  final GatedCamera track;
  @override
  final CameraDevice? device;
  final CameraQuality quality;
  final void Function(_OwnCamera own) _onClosed;

  /// Whether it is for others too.
  bool isSent = false;
  bool isPublished = false;
  bool _isBack = false;

  /// Whether the others are being told that the picture comes or goes.
  bool isTelling = false;

  num? frames;
  int quietLooks = 0;

  @override
  rtc.MediaStream get _stream => track.mediaStream;

  /// What the camera really gives, which can be less than what we asked for.
  VideoDimensions get size => _renderer.videoWidth > 0
      ? VideoDimensions(_renderer.videoWidth, _renderer.videoHeight)
      : VideoDimensions(quality.width, quality.height);

  @override
  bool get isMirrored => !_isBack;

  @override
  bool get isInUse => false;

  @override
  Behind get behind => track.background?.behind ?? Behind.asItIs;
  @override
  set behind(Behind behind) => track.background?.behind = behind;

  @override
  ValueListenable<BackgroundState>? get background => track.background?.state;

  @override
  void tryBackgroundAgain() => track.background?.again();

  @override
  Future<void> turnAround() async {
    if (await rtc.Helper.switchCamera(track.mediaStreamTrack)) {
      _isBack = !_isBack;
    }
  }

  @override
  Future<void> close() async {
    if (!isSent) await stop();
  }

  Future<void>? _stopping;

  Future<void> stop() => _stopping ??= _stop();

  Future<void> _stop() async {
    _onClosed(this);
    await track.stop();
    _letGo();
  }
}

/// The camera that is on, as this person alone sees it, to change what is behind them.
class _Look extends _Shown {
  _Look(this.own, this.look)
    : _stream = MediaStreamNative(look.streamId, 'local');

  final _OwnCamera own;
  final CameraLook look;
  @override
  final rtc.MediaStream _stream;
  bool _isClosed = false;

  @override
  CameraDevice? get device => own.device;
  @override
  bool get isMirrored => own.isMirrored;
  @override
  bool get isInUse => true;

  @override
  Behind get behind => look.behind;
  @override
  set behind(Behind behind) => look.behind = behind;

  @override
  ValueListenable<BackgroundState> get background => look.state;

  @override
  void tryBackgroundAgain() => look.again();

  @override
  Future<void> turnAround() async {}

  @override
  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;
    look.end();
    _letGo();
    try {
      await _stream.dispose();
    } catch (_) {
      // It carries nothing any more.
    }
  }
}

/// Shows one camera, and says how large it stands on the screen.
class _Picture extends StatefulWidget {
  const _Picture(this.cameras, this.personId);

  final CallCameras cameras;
  final String personId;

  @override
  State<_Picture> createState() => _PictureState();
}

class _PictureState extends State<_Picture> {
  Size? _size;

  @override
  void didUpdateWidget(_Picture old) {
    super.didUpdateWidget(old);
    if (old.personId == widget.personId && old.cameras == widget.cameras) {
      return;
    }
    _leave(old);
    _size = null;
  }

  @override
  void dispose() {
    _leave(widget);
    super.dispose();
  }

  /// Not while widgets are being built, because others listen.
  void _leave(_Picture from) => scheduleMicrotask(() {
    from.cameras._received?.place(from.personId, this, null);
    from.cameras._change();
  });

  void _fit(Size size) {
    if (size == _size || size.isEmpty || !size.isFinite) return;
    _size = size;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _size != size) return;
      widget.cameras._received?.place(widget.personId, this, size);
      widget.cameras._change();
    });
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, limits) {
      _fit(limits.biggest * MediaQuery.devicePixelRatioOf(context));
      return ListenableBuilder(
        listenable: widget.cameras,
        builder: (context, _) {
          final cameras = widget.cameras;
          if (widget.personId == cameras._call?.me) {
            return cameras._own?.picture ?? const SizedBox.shrink();
          }
          final track = cameras._received?.trackOf(widget.personId);
          return track == null
              ? const SizedBox.shrink()
              : VideoTrackRenderer(
                  track,
                  key: ValueKey(track.mediaStreamTrack.id),
                  fit: VideoViewFit.contain,
                );
        },
      );
    },
  );
}

/// Whether nobody can see the app in [state]. The system's own questions, and a small
/// picture over other apps, only make it inactive. So does minimizing the app's own window
/// on a computer while a stream has another one.
bool isOffScreen(AppLifecycleState? state) =>
    state == AppLifecycleState.hidden || state == AppLifecycleState.paused;

/// The cameras of this computer or phone.
CallCameras camerasHere() => CallCameras(
  hasBackgrounds: CameraBackground.isSupported,
  stopsOffScreen: Platform.isAndroid,
);
