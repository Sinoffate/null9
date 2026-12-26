// These tracks check encryption before they carry anything. That needs parts of
// the kit that it keeps for itself.
// ignore_for_file: invalid_use_of_internal_member

import 'dart:math';

import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart';

import 'loudness.dart';

/// Keeps a track closed until [isAllowed] says that it may carry something.
mixin _Gated on LocalTrack {
  bool Function() get isAllowed;
  bool _isPersonUnmuting = false;

  /// Whether the device was closed for good.
  bool get isStopped => _isStopped;
  bool _isStopped = false;

  /// The kit closes a track too when the server lets go of it. Two at once would
  /// trip over each other, so the second waits for the first.
  @override
  Future<bool> stop() {
    _isStopped = true;
    return _stopping ??= super.stop();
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

class GatedMicrophone extends LocalAudioTrack with _Gated {
  GatedMicrophone(
    rtc.MediaStream stream,
    rtc.MediaStreamTrack track,
    this.isAllowed,
  ) : super(
        TrackSource.microphone,
        stream,
        track,
        const AudioCaptureOptions(),
      ) {
    track.enabled = false;
  }

  /// Opens the microphone. It carries silence until [isAllowed] is true.
  static Future<GatedMicrophone> open(bool Function() isAllowed) async {
    final stream = await LocalTrack.createStream(const AudioCaptureOptions());
    return GatedMicrophone(stream, stream.getAudioTracks().first, isAllowed);
  }

  /// Reports how loud the microphone is about every 20 ms, also while closed or
  /// muted. Ends with the track, or when the returned function is called.
  Future<void> Function() listenToLevel(void Function(double level) onLevel) {
    // Sound arrives in pieces of 10 ms.
    double? previous;
    return addAudioRenderer(
      options: const AudioRendererOptions(sampleRate: 48000),
      onFrame: (piece) {
        final level = loudness(piece.data);
        if (previous case final other?) {
          onLevel(max(level, other));
          previous = null;
        } else {
          previous = level;
        }
      },
    );
  }

  @override
  final bool Function() isAllowed;
}

class GatedScreen extends LocalVideoTrack with _Gated {
  GatedScreen(
    rtc.MediaStream stream,
    rtc.MediaStreamTrack track,
    ScreenShareCaptureOptions options,
    this.isAllowed,
  ) : super(TrackSource.screenShareVideo, stream, track, options) {
    track.enabled = false;
  }

  /// Starts capturing. It carries a blank picture until [isAllowed] is true.
  static Future<GatedScreen> open(
    ScreenShareCaptureOptions options,
    bool Function() isAllowed,
  ) async {
    final stream = await LocalTrack.createStream(options);
    return GatedScreen(
      stream,
      stream.getVideoTracks().first,
      options,
      isAllowed,
    );
  }

  @override
  final bool Function() isAllowed;
}
