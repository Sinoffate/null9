import 'dart:async';

import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart';

import 'call_encryption.dart';
import 'gated_tracks.dart';
import 'own_share.dart';
import 'share_support.dart';

/// What the person chose for the picture that they share.
typedef ShareWish = ({int frameRate, int? width, int? height, int? maxKbps});

/// The size of the pictures that go out, from the kit's report on them.
PictureSize? sentSizeIn(Map<dynamic, dynamic>? report) => switch (report) {
  {'frameWidth': final num width, 'frameHeight': final num height} => (
    width: width.round(),
    height: height.round(),
  ),
  _ => null,
};

/// A screen that the kit captures, while it goes out over one connection.
class KitShare implements ShareOutput {
  /// [_isOver] says whether [track] still belongs to this. [_onFailed] runs when it could
  /// not be sent.
  KitShare({
    required this._room,
    required this._encryption,
    required this.track,
    required this._encodingFor,
    required this._isOver,
    required this._onFailed,
  });

  final Room _room;
  final CallEncryption _encryption;
  final GatedScreen track;
  final ShareEncoding Function(PictureSize? source) _encodingFor;
  final bool Function() _isOver;
  final void Function() _onFailed;

  /// The publications that ended only so that the picture can have another name.
  final _renamed = <String>{};
  LocalTrackPublication? _publication;
  Future<void> _publishing = Future.value();

  ShareEncoding? _encoding;
  PictureSize? _source;
  num _settledAt = 0;

  /// Whether the picture goes out encrypted, with the keys that it should have.
  bool get isEncrypted => switch (_publication) {
    final publication? =>
      publication.track == track && _encryption.isWorkingOn(publication),
    null => false,
  };

  /// Whether [publication] ended because this wanted it to.
  bool didEnd(LocalTrackPublication publication) =>
      _renamed.remove(publication.sid);

  @override
  void use(SentKeys? keys) {
    // Nothing goes out under the old name any more.
    track.mediaStreamTrack.enabled = false;
    final before = _publishing;
    _publishing = _change(before, keys);
    _publishing.ignore();
  }

  Future<void> _change(Future<void> before, SentKeys? keys) async {
    await before.onError((_, _) {});
    if (_isOver()) return;
    if (_publication case final old?) {
      _publication = null;
      _renamed.add(old.sid);
      await track.keepWhile(
        () => _room.localParticipant!.removePublishedTrack(old.sid),
      );
      _encryption.forgetTrack(track);
    }
    if (keys == null || _isOver()) return;
    _encryption.useFor(track, keys);
    final encoding = _encoding = _encodingFor(null);
    _settledAt = 0;
    try {
      _publication = await _room.localParticipant!.publishVideoTrack(
        track,
        publishOptions: VideoPublishOptions(
          name: keys.name,
          videoCodec: 'vp8',
          simulcast: false,
          backupVideoCodec: const BackupVideoCodec(enabled: false),
          screenShareEncoding: VideoEncoding(
            maxFramerate: encoding.frameRate,
            maxBitrate: encoding.bitrate,
          ),
        ),
      );
    } catch (_) {
      if (!_isOver()) _onFailed();
    }
  }

  /// Keeps to the limits. Call this every few seconds, because a shared window can change
  /// size.
  Future<void> applyLimits() async {
    final sender = track.sender;
    if (sender == null || _publication == null) return;
    Map<dynamic, dynamic>? sent;
    try {
      sent = (await sender.getStats())
          .where((report) => report.type == 'outbound-rtp')
          .firstOrNull
          ?.values;
    } catch (_) {
      return; // The connection is being rebuilt.
    }
    final sentSize = sentSizeIn(sent);
    final frames = sent?['framesEncoded'] as num? ?? 0;
    // Just after a change, the report is still about frames from before it.
    if (sentSize != null && frames >= _settledAt) {
      _source = captured(sentSize, _encoding?.shrinkBy ?? 1, _source);
    }
    final wanted = _encodingFor(_source);
    if (wanted == _encoding || _isOver()) return;
    // Name only what changes. The library refuses a change to anything else.
    var isDone = false;
    try {
      isDone = await sender.setParameters(
        rtc.RTCRtpParameters(
          encodings: [
            rtc.RTCRtpEncoding(
              maxFramerate: wanted.frameRate,
              maxBitrate: wanted.bitrate,
              scaleResolutionDownBy: wanted.shrinkBy,
            ),
          ],
        ),
      );
    } catch (_) {
      // The next check tries again.
    }
    if (!isDone) return;
    _encoding = wanted;
    _settledAt = frames + 10;
  }
}
