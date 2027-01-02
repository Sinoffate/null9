// These tracks check encryption before they carry anything. That needs parts of
// the kit that it keeps for itself.
// ignore_for_file: invalid_use_of_internal_member

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:camera_background/camera_background.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart';
import 'package:soundboard/soundboard.dart';

import 'loudness.dart';
import 'microphone_use.dart';
import 'own_loop.dart';
import 'phone_screen.dart';
import 'share_sound.dart';
import 'steady_recording.dart';

/// Keeps a track closed until [isAllowed] says that it may carry something.
mixin _Gated on LocalTrack {
  bool Function() get isAllowed;
  bool _isPersonUnmuting = false;

  /// Whether the device was closed for good.
  bool get isStopped => _isStopped;
  bool _isStopped = false;

  /// The kit closes a track too when the server lets go of it. Two at once would
  /// trip over each other, so the second waits for the first.
  /// It closes again after that, because opening it anew can have been under way.
  @override
  Future<bool> stop() {
    _isStopped = true;
    return _stopping ??= super.stop().whenComplete(() => _stopping = null);
  }

  Future<bool>? _stopping;

  @override
  Future<void> enable() async {
    if (isAllowed()) {
      await super.enable();
    } else {
      mediaStreamTrack.enabled = false;
    }
  }

  /// Whether someone else muted this since the person last unmuted it.
  bool get isMutedByOthers => _isMutedByOthers;
  bool _isMutedByOthers = false;

  /// The kit calls this when the server says that someone else muted the track.
  /// It keeps the device open so that unmuting is instant.
  @override
  Future<bool> mute({bool stopOnMute = false}) {
    _isMutedByOthers = true;
    return super.mute(stopOnMute: false);
  }

  Future<void> muteByPerson() => super.mute(stopOnMute: false);

  /// Works only as part of [unmuteByPerson].
  @override
  Future<bool> unmute({bool stopOnMute = false}) async =>
      _isPersonUnmuting && await super.unmute(stopOnMute: false);

  Future<void> unmuteByPerson() async {
    _isMutedByOthers = false;
    _isPersonUnmuting = true;
    try {
      await unmute();
    } finally {
      _isPersonUnmuting = false;
    }
  }

  @override
  void updateMediaStreamAndTrack(
    rtc.MediaStream stream,
    rtc.MediaStreamTrack track,
  ) {
    track.enabled = false;
    super.updateMediaStreamAndTrack(stream, track);
  }
}

/// The track of a [GatedMicrophone]. Whoever opens it, the noise remover is awake before,
/// and rests only after it has closed. What listens for trouble hears it only while it is open.
class _MicrophoneTrack extends rtc.MediaStreamTrack {
  _MicrophoneTrack(this._track, this._use);

  final rtc.MediaStreamTrack _track;
  final MicrophoneUse _use;
  bool _isStopped = false;

  @override
  bool get enabled => _track.enabled;

  /// A stopped one stays closed, because nothing would say that it closed again.
  @override
  set enabled(bool isOpen) {
    if (isOpen && !_isStopped) {
      _use.add(this);
      _track.enabled = true;
      _use.opened(this);
    } else {
      _use.closing(this);
      _track.enabled = false;
      _use.remove(this);
    }
  }

  @override
  Future<void> stop() {
    _close();
    return _track.stop();
  }

  @override
  Future<void> dispose() {
    _close();
    // ignore: deprecated_member_use
    return _track.dispose();
  }

  void _close() {
    _isStopped = true;
    _use.closing(this);
    if (_track.enabled) _track.enabled = false;
    _use.remove(this);
  }

  @override
  String? get id => _track.id;
  @override
  String? get label => _track.label;
  @override
  String? get kind => _track.kind;
  @override
  bool? get muted => _track.muted;
  @override
  Map<String, dynamic> getSettings() => _track.getSettings();
  @override
  Map<String, dynamic> getConstraints() => _track.getConstraints();

  @override
  rtc.StreamTrackCallback? get onMute => _track.onMute;
  @override
  set onMute(rtc.StreamTrackCallback? call) => _track.onMute = call;
  @override
  rtc.StreamTrackCallback? get onUnMute => _track.onUnMute;
  @override
  set onUnMute(rtc.StreamTrackCallback? call) => _track.onUnMute = call;
  @override
  rtc.StreamTrackCallback? get onEnded => _track.onEnded;
  @override
  set onEnded(rtc.StreamTrackCallback? call) => _track.onEnded = call;
}

class GatedMicrophone extends LocalAudioTrack with _Gated {
  GatedMicrophone(
    rtc.MediaStream stream,
    rtc.MediaStreamTrack track,
    bool Function() isAllowed, {
    bool hasBuiltInNoiseRemoval = true,
    TrackSource source = TrackSource.microphone,
    MicrophoneUse? use,
  }) : this._(
         stream,
         track,
         isAllowed,
         hasBuiltInNoiseRemoval,
         source,
         use ?? MicrophoneUse.shared,
       );

  GatedMicrophone._(
    rtc.MediaStream stream,
    rtc.MediaStreamTrack track,
    this.isAllowed,
    this._hasBuiltInNoiseRemoval,
    TrackSource source,
    this._use,
  ) : super(
        source,
        stream,
        _MicrophoneTrack(track, _use),
        _options(_hasBuiltInNoiseRemoval),
      ) {
    mediaStreamTrack.enabled = false;
  }

  final MicrophoneUse _use;

  /// Opens the microphone. It carries silence until [isAllowed] is true.
  static Future<GatedMicrophone> open(
    bool Function() isAllowed, {
    bool builtInNoiseRemoval = true,
  }) => _open(isAllowed, builtInNoiseRemoval);

  /// The same for the viewers of a share. This keeps the media library on [deviceId], which
  /// would otherwise go back to the system's first one, also for a call. The media server
  /// gets it as the sound of a screen. See `docs/watch-keys.md`.
  static Future<GatedMicrophone> openForViewers(
    bool Function() isAllowed, {
    required bool builtInNoiseRemoval,
    String? deviceId,
  }) => _open(
    isAllowed,
    builtInNoiseRemoval,
    deviceId: deviceId,
    source: TrackSource.screenShareAudio,
  );

  /// The same for a voice message, without a call. WebRTC hands over sound only while it
  /// sends it somewhere, so this sends it to the app itself, which does not play it.
  static Future<GatedMicrophone> openForMessage(
    bool Function() isAllowed, {
    required bool builtInNoiseRemoval,
    String? deviceId,
  }) async {
    final stream = await LocalTrack.createStream(
      _options(builtInNoiseRemoval, deviceId),
    );
    final loop = OwnLoop();
    final microphone = GatedMicrophone(
      stream,
      stream.getAudioTracks().first,
      isAllowed,
      hasBuiltInNoiseRemoval: builtInNoiseRemoval,
    ).._loop = loop;
    try {
      await loop.open(microphone.mediaStreamTrack, stream, isHeard: false);
      return microphone;
    } catch (_) {
      await microphone.stop();
      await microphone.dispose();
      rethrow;
    }
  }

  static Future<GatedMicrophone> _open(
    bool Function() isAllowed,
    bool builtInNoiseRemoval, {
    String? deviceId,
    TrackSource source = TrackSource.microphone,
  }) async {
    final options = _options(builtInNoiseRemoval, deviceId);
    final recording = await SteadyRecording.start(
      await LocalTrack.createStream(options),
    );
    try {
      final stream = await LocalTrack.createStream(options);
      return GatedMicrophone(
        stream,
        stream.getAudioTracks().first,
        isAllowed,
        hasBuiltInNoiseRemoval: builtInNoiseRemoval,
        source: source,
      ).._recording = recording;
    } catch (_) {
      await recording.stop();
      rethrow;
    }
  }

  SteadyRecording? _recording;
  OwnLoop? _loop;

  /// Closes the track first. WebRTC only counts open ones, and would go on recording
  /// without any if one goes away while it is open.
  @override
  Future<bool> stop() async {
    mediaStreamTrack.enabled = false;
    final recording = _recording;
    _recording = null;
    final loop = _loop;
    _loop = null;
    try {
      return await super.stop();
    } finally {
      await recording?.stop();
      await loop?.close();
    }
  }

  @override
  void updateMediaStreamAndTrack(
    rtc.MediaStream stream,
    rtc.MediaStreamTrack track,
  ) {
    mediaStreamTrack.enabled = false;
    super.updateMediaStreamAndTrack(stream, _MicrophoneTrack(track, _use));
  }

  /// The kit drops the old track without calling [stop], so this closes it too.
  @override
  Future<void> restartTrack([LocalTrackOptions? options]) async {
    // Without a sender, the kit throws and keeps the old one.
    if (sender != null) mediaStreamTrack.enabled = false;
    await super.restartTrack(options);
  }

  static AudioCaptureOptions _options(
    bool builtInNoiseRemoval, [
    String? deviceId,
  ]) => AudioCaptureOptions(
    noiseSuppression: builtInNoiseRemoval,
    deviceId: deviceId,
  );

  /// The device that the person changed to, or null while it is still the one that this
  /// opened with. Opening it again without an id would go back to the system's first one.
  String? deviceId;

  /// Whether WebRTC's own noise suppression runs on it.
  bool get hasBuiltInNoiseRemoval => _hasBuiltInNoiseRemoval;
  bool _hasBuiltInNoiseRemoval;

  /// Opens the microphone again, because WebRTC decides this while opening it. It is
  /// closed after this, like a new one. Throws while the connection is being rebuilt.
  Future<void> setBuiltInNoiseRemoval(bool isOn) async {
    String? opened;
    do {
      opened = deviceId;
      await restartTrack(_options(isOn, opened));
      // The person can change to another device meanwhile.
    } while (opened != deviceId);
    _hasBuiltInNoiseRemoval = isOn;
  }

  /// Reports how loud the microphone is about every 20 ms, also while closed or
  /// muted. Ends with the track, or when the returned function is called.
  Future<void> Function() listenToLevel(void Function(double level) onLevel) {
    // Sound arrives in pieces of 10 ms.
    double? previous;
    return listen((sound) {
      final level = loudness(sound);
      if (previous case final other?) {
        onLevel(max(level, other));
        previous = null;
      } else {
        previous = level;
      }
    });
  }

  /// Hands over what the microphone picks up, also while closed or muted: one channel of
  /// little-endian 16-bit samples, 48000 a second. Ends as [listenToLevel] does.
  Future<void> Function() listen(void Function(Uint8List sound) onSound) =>
      addAudioRenderer(
        options: const AudioRendererOptions(sampleRate: 48000),
        onFrame: (piece) => onSound(piece.data),
      );

  @override
  final bool Function() isAllowed;
}

/// Carries the sounds that a person plays, and never a microphone.
class GatedSound extends LocalAudioTrack with _Gated {
  GatedSound(
    rtc.MediaStream stream,
    rtc.MediaStreamTrack track,
    this.isAllowed, {
    required this.hasBuiltInNoiseRemoval,
  }) : super(
         TrackSource.microphone,
         stream,
         track,
         _options(hasBuiltInNoiseRemoval),
       ) {
    track.enabled = false;
  }

  /// WebRTC cleans no sound that comes from here. But the options of the newest track count
  /// for all of them, so [builtInNoiseRemoval] has to be that of the microphone.
  static Future<GatedSound> open(
    bool Function() isAllowed, {
    required bool builtInNoiseRemoval,
  }) async {
    final stream = await LocalTrack.createStream(_options(builtInNoiseRemoval));
    return GatedSound(
      stream,
      stream.getAudioTracks().first,
      isAllowed,
      hasBuiltInNoiseRemoval: builtInNoiseRemoval,
    );
  }

  static AudioCaptureOptions _options(bool builtInNoiseRemoval) =>
      GatedMicrophone._options(builtInNoiseRemoval, SoundboardOutput.deviceId);

  final bool hasBuiltInNoiseRemoval;

  @override
  final bool Function() isAllowed;
}

/// The sound of what we share. It comes from [ShareSound], not from a microphone.
class GatedShareSound extends LocalAudioTrack with _Gated {
  GatedShareSound(
    rtc.MediaStream stream,
    rtc.MediaStreamTrack track,
    this.isAllowed, {
    required this.hasBuiltInNoiseRemoval,
  }) : super(
         TrackSource.screenShareAudio,
         stream,
         track,
         _options(hasBuiltInNoiseRemoval),
       ) {
    track.enabled = false;
  }

  /// WebRTC cleans no sound that comes from here. But the options of the newest track count
  /// for all of them, so [builtInNoiseRemoval] has to be that of the microphone.
  static Future<GatedShareSound> open(
    bool Function() isAllowed, {
    required bool builtInNoiseRemoval,
  }) async {
    final stream = await LocalTrack.createStream(_options(builtInNoiseRemoval));
    return GatedShareSound(
      stream,
      stream.getAudioTracks().first,
      isAllowed,
      hasBuiltInNoiseRemoval: builtInNoiseRemoval,
    );
  }

  static AudioCaptureOptions _options(bool builtInNoiseRemoval) =>
      GatedMicrophone._options(builtInNoiseRemoval, ShareSound.deviceId);

  final bool hasBuiltInNoiseRemoval;

  @override
  final bool Function() isAllowed;
}

class GatedScreen extends LocalVideoTrack with _Gated {
  GatedScreen(
    rtc.MediaStream stream,
    rtc.MediaStreamTrack track,
    ScreenShareCaptureOptions options,
    this.isAllowed, [
    this._phone,
  ]) : super(TrackSource.screenShareVideo, stream, track, options) {
    track.enabled = false;
  }

  /// Starts capturing. It carries a blank picture until [isAllowed] is true. Null if a
  /// phone asked the person, and they don't want to.
  static Future<GatedScreen?> open(
    ScreenShareCaptureOptions options,
    bool Function() isAllowed,
  ) async {
    if (Platform.isAndroid) return openOnPhone(options, isAllowed);
    final stream = await LocalTrack.createStream(options);
    return GatedScreen(
      stream,
      stream.getVideoTracks().first,
      options,
      isAllowed,
    );
  }

  /// The same on a phone.
  static Future<GatedScreen?> openOnPhone(
    ScreenShareCaptureOptions options,
    bool Function() isAllowed,
  ) async {
    final phone = await PhoneScreen.open();
    if (phone == null) return null;
    return GatedScreen(phone.stream, phone.track, options, isAllowed, phone);
  }

  final PhoneScreen? _phone;

  /// Completes if a phone ends it by itself. Then this still has to be stopped.
  Future<ScreenEnd>? get endedByPhone => _phone?.ended;

  @override
  Future<bool> stop() async {
    final stopping = super.stop();
    await _phone?.stop();
    return stopping;
  }

  /// Runs [unpublish], and keeps capturing. The kit lets go of a track together with its
  /// publication, and the media library crashes when such a track is published again.
  Future<void> keepWhile(Future<void> Function() unpublish) async {
    _keeping++;
    try {
      await unpublish();
    } finally {
      _keeping--;
    }
  }

  /// They can be inside each other.
  int _keeping = 0;

  /// Whether viewers hear from the media server that there is no picture now, so that their
  /// apps say "Paused". It only tells them: what goes out is up to [isAllowed]. The capture
  /// goes on.
  bool get isPaused => _isPaused;
  var _isPaused = false;
  set isPaused(bool isPaused) {
    if (isPaused == _isPaused) return;
    _isPaused = isPaused;
    // One after the other, or the kit would leave out the second.
    _pausing = _pausing
        .then((_) => isPaused ? muteByPerson() : unmuteByPerson())
        .onError((_, _) {});
  }

  Future<void> _pausing = Future.value();

  @override
  Future<bool> dispose() async => _keeping == 0 && await super.dispose();

  @override
  final bool Function() isAllowed;
}

/// Carries what a camera sees. Until [send], it is only for the person themselves, and is
/// not published. From then on it is blank whenever [isAllowed] is false, for them too.
class GatedCamera extends LocalVideoTrack with _Gated {
  GatedCamera(
    rtc.MediaStream stream,
    rtc.MediaStreamTrack track,
    CameraCaptureOptions options, {
    this.background,
  }) : super(TrackSource.camera, stream, track, options);

  /// What stands before the camera, also while the person shows their room as it is. Null on
  /// a phone.
  final CameraBackground? background;

  static Future<GatedCamera> open(
    CameraCaptureOptions options, [
    Behind behind = Behind.asItIs,
  ]) async =>
      guard(await LocalTrack.createStream(options), options, behind: behind);

  /// Puts [behind] before the camera in [stream], which nothing shows or sends yet. If that
  /// doesn't work, it closes the camera and throws.
  static Future<GatedCamera> guard(
    rtc.MediaStream stream,
    CameraCaptureOptions options, {
    required Behind behind,
    CameraBackground? Function(String trackId, Behind behind) attach =
        CameraBackground.attach,
  }) async {
    final track = stream.getVideoTracks().first;
    final background = attach(track.id!, behind);
    if (background == null && behind != Behind.asItIs) {
      await track.stop();
      await stream.dispose();
      throw StateError('Nothing can stand before this camera.');
    }
    return GatedCamera(stream, track, options, background: background);
  }

  /// The camera stops first. Without its guard, the next picture would be a clear one.
  @override
  Future<bool> stop() async {
    final didStop = await super.stop();
    background?.close();
    return didStop;
  }

  /// That would open the camera anew, with nothing before it.
  @override
  Future<void> restartTrack([LocalTrackOptions? options]) =>
      throw UnsupportedError('Open another camera instead.');

  bool Function()? _maySend;

  /// Closes the track, and lets [maySend] decide from now on. Call this before publishing it.
  void send(bool Function() maySend) {
    _maySend = maySend;
    mediaStreamTrack.enabled = false;
  }

  @override
  bool Function() get isAllowed => _maySend ?? _always;

  static bool _always() => true;
}
