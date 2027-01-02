import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Widget;

import 'call_access.dart';
import 'call_service.dart';
import 'cover.dart';
import 'share_support.dart';
import 'stream_details.dart';
import 'watch_agreement.dart';

export 'watch_agreement.dart' show StreamPlace;

/// What streaming needs from the Null9 server.
abstract interface class StreamServer {
  /// The voice channel that the stream belongs to.
  String get channelId;

  /// Says that this device streams from now on. Throws a [CallException] if it may not.
  Future<StreamPlace> begin();

  /// Asks for a connection that only sends a picture, and with [withSound] its sound if
  /// this person may speak there. Null if there is none right now. Throws a
  /// [CallException] if this person may not share there.
  Future<SharePlace?> askForPlace({required bool withSound});
}

/// Sends this device's screen without being in a call, or beside it. See
/// `docs/streams.md`. This never opens a microphone.
abstract interface class Streaming {
  ValueListenable<StreamState> get state;

  /// Starts to capture [source], then has [server] begin the stream. So there is none if
  /// the person changes their mind. Throws a [CallException] if it does not work out. The
  /// other values are as for [CallService.startShare].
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
  });

  Future<void> stop();

  /// The same as [CallService.cover], for the stream.
  void cover(Cover? cover);

  /// The same as [CallService.zoom], for the stream.
  void zoom({required bool isOn});

  /// The same as [CallService.coverFor], for the stream. That one passes it on.
  void coverFor(List<CoveringApp> apps);

  /// The same as [CallService.checkAgain], for the stream.
  void checkAgain();

  /// The same as [CallService.sharedPart], for the stream.
  SharedPart? get sharedPart;

  /// The same as [CallService.preview], for the stream.
  Widget? get preview;

  /// Measures the picture on its way to the media server while someone listens. It gives null
  /// while none goes out. Null without a stream. [every] is for what the app sends itself, and a
  /// program of its own says it about every second.
  Stream<StreamDetails?>? measure({required Duration every});

  /// Sets the server's limits, for this stream and later ones.
  Future<void> limit(ShareLimits limits);
}

enum StreamPhase {
  off,

  /// Nothing goes out yet.
  starting,
  live,

  /// The connection was lost. It comes back by itself, or the stream ends.
  reconnecting,
}

@immutable
class StreamState {
  const StreamState({
    this.phase = StreamPhase.off,
    this.channelId,
    this.streamId,
    this.isEncrypted = false,
    this.hasSound = false,
    this.soundNotice,
    this.notice,
    this.encoder,
    this.format,
    this.isHeld = false,
    this.covering = Covering.off,
    this.zooming = Zooming.impossible,
    this.framing = Framing.whole,
    this.check = ScreenCheck.none,
  });

  final StreamPhase phase;

  /// Null while [phase] is [StreamPhase.off].
  final String? channelId;

  /// Null until the server knows the stream.
  final String? streamId;

  /// Whether everything that goes out is encrypted. Without viewers nothing does.
  final bool isEncrypted;

  /// Whether the sound goes along.
  final bool hasSound;

  /// Why the sound that the person wanted is not there, while the stream goes on.
  final String? soundNotice;

  /// Why the last stream ended by itself. Null once there is another one.
  final String? notice;

  /// What encodes the picture, where the person can choose that.
  final ShareEncoder? encoder;

  /// What it goes out as. Null unless this person chose a newer format.
  final FormatInUse? format;

  /// Whether viewers see no picture, because a phone call held it back. See
  /// [CallService.makeWay].
  final bool isHeld;

  /// How far the cover is that [Streaming.cover] asked for.
  final Covering covering;

  /// Whether viewers see only a part of it, as [Streaming.zoom] asked.
  final Zooming zooming;

  /// How much of the screen viewers see.
  final Framing framing;

  /// Whether an app that covers the screen is open there.
  final ScreenCheck check;

  bool get isOn => phase != StreamPhase.off;

  List<Object?> get _all => [
    phase,
    channelId,
    streamId,
    isEncrypted,
    hasSound,
    soundNotice,
    notice,
    encoder,
    format,
    isHeld,
    covering,
    zooming,
    framing,
    check,
  ];
  @override
  bool operator ==(Object other) =>
      other is StreamState && listEquals(other._all, _all);
  @override
  int get hashCode => Object.hashAll(_all);
}
