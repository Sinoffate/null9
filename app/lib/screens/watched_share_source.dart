import 'package:flutter/widgets.dart';

import '../call/watching.dart';
import '../pointing/dot_over.dart';
import '../pointing/pointing_notice.dart';
import '../state/session.dart';
import '../stream_details/stream_details_button.dart';
import '../stream_reactions/floating_reactions.dart';
import '../stream_reactions/reactions_button.dart';
import '../stream_windows/stream_source.dart';
import 'only_sound.dart';
import 'share_volume.dart';
import 'picture_size_button.dart';
import 'stream_view.dart';
import 'watching_view.dart';

/// A share that this person watches.
class WatchedShareSource implements StreamSource {
  WatchedShareSource(this._session, this._opened, {this.canReact = true});

  final Session _session;
  final WatchedShare _opened;

  /// Whether the controls have buttons for reactions, for only the sound and for the size. A
  /// small picture has no room for them.
  final bool canReact;

  Watching get _watching => _session.calls.watching;
  WatchedShare? get _share => _watching.state.value.watched
      .where((one) => one.id == _opened.id)
      .firstOrNull;

  @override
  int get id => _opened.id;
  @override
  String get name => _opened.name;
  @override
  String get title => screenTitle(name);
  @override
  late final Listenable changes = Listenable.merge([
    _watching.state,
    // Also hears when this person turns them off.
    _session.streamReactions,
  ]);

  @override
  String? get waiting {
    final share = _share;
    if (share == null || share.hasPicture && !share.isResting) return null;
    if (share.isOnlySound) return onlySoundStatus(share);
    return noteOf(share, isInCall: false)?.title ?? watchStatus(share);
  }

  @override
  StreamEnd? get end {
    final share = _share;
    // Windows and the full screen close with the picture. The page keeps the rest.
    if (share == null || share.isOnlySound) return const StreamEnd.now();
    return share.phase == WatchPhase.ended
        ? StreamEnd(noteOf(share, isInCall: false)!.title)
        : null;
  }

  @override
  Widget picture() => switch (_share) {
    final share? => ReactionsOver(
      session: _session,
      channelId: share.channelId,
      streamId: share.streamId,
      child: WatchedDot(watching: _watching, share: share),
    ),
    null => const SizedBox.shrink(),
  };

  @override
  bool get isPointing => _share?.turn == PointingTurn.on;

  @override
  List<Widget> controls({ValueChanged<bool>? onHold}) => [
    // Elsewhere the notice above the picture says it.
    if (_share case final share? when onHold != null)
      PointingControls(
        watching: _watching,
        share: share,
        hasOthersBeside: true,
      ),
    if (_share case final share? when share.hasSound)
      ShareVolumeButton(session: _session, share: share, onHold: onHold),
    if (_share case final share?
        when canReact &&
            share.hasPicture &&
            share.hasSound &&
            _session.triesLater)
      OnlySoundButton(session: _session, share: share),
    if (_share
        case WatchedShare(
          hasPicture: true,
          :final channelId,
          streamId: final streamId?,
        )
        when canReact && _session.hasStreamReactions(channelId))
      ReactionsButton(
        session: _session,
        channelId: channelId,
        streamId: streamId,
        name: name,
        onHold: onHold,
      ),
    if (_share case final share?
        when canReact && share.hasPicture && share.hasTwoSizes)
      PictureSizeButton(watching: _watching, share: share, onHold: onHold),
    StreamDetailsButton(
      sharer: name,
      measure: () => _watching.detailsOf(_opened),
      viewers: StreamViewers(
        session: _session,
        viewersNow: () => _share?.viewers ?? const [],
      ),
      // The page itself has the number already.
      showsCount: onHold != null,
      onHold: onHold,
    ),
  ];

  @override
  Widget? side({required VoidCallback onClose}) =>
      switch (_session.streams.find(_share?.streamId ?? '')) {
        final stream? => StreamSide(
          session: _session,
          stream: stream,
          isInWindow: true,
          onClose: onClose,
        ),
        null => null,
      };
}
