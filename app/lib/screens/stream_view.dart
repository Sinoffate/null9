import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../call/watching.dart';
import '../call_activities/call_activities.dart';
import '../predictions/prediction_places.dart';
import '../pointing/pointing_notice.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../state/streams.dart';
import '../stream_log/summary_parts.dart';
import '../stream_windows/stream_picture.dart';
import '../stream_windows/stream_stage.dart' show OverPicture;
import '../theme/palette.dart';
import '../theme/reading.dart';
import '../watch_together/video_view.dart';
import 'call_bar.dart';
import 'only_sound.dart';
import 'share_viewers.dart';
import 'stream_microphone.dart';
import 'streams_view.dart';
import 'timeline_view.dart';
import 'watch_parts.dart';
import 'watched_share_source.dart';
import 'watched_tiles.dart';
import 'watching_view.dart';

const _side = 'stream.side';

/// The share through which this device watches [streamId], if it does.
WatchedShare? watchedStream(Session session, String streamId) => session
    .calls
    .watching
    .state
    .value
    .watched
    .where((one) => one.streamId == streamId)
    .lastOrNull;

/// One stream with its chat. The chat stays when the stream is over, and can be read
/// without watching.
class StreamPage extends StatefulWidget {
  const StreamPage({
    super.key,
    required this.session,
    required this.settings,
    required this.stream,
    required this.onList,
    required this.onSelected,
    required this.onShowAll,
    this.onBack,
  });

  final Session session;
  final Settings settings;

  /// As it was when it was opened.
  final Message stream;

  /// Leads to the list of all streams.
  final VoidCallback onList;

  /// Called to look at something else that this person watches.
  final void Function(WatchedShare share) onSelected;

  /// Shows everything that they watch at once.
  final VoidCallback onShowAll;

  /// Leads back on a phone.
  final VoidCallback? onBack;

  @override
  State<StreamPage> createState() => _StreamPageState();
}

class _StreamPageState extends State<StreamPage> {
  Session get _session => widget.session;

  Message get _stream =>
      _session.streams.find(widget.stream.id) ??
      switch (_session.thread?.root) {
        final root? when root.id == widget.stream.id => root,
        _ => widget.stream,
      };

  @override
  void initState() {
    super.initState();
    // It tells everyone, which must wait until this is built.
    scheduleMicrotask(() {
      if (mounted) _session.openStream(widget.stream);
    });
  }

  @override
  void dispose() {
    scheduleMicrotask(() {
      _session
        ..videos.leave(widget.stream.id)
        ..leaveStream(widget.stream.id);
    });
    super.dispose();
  }

  void _watch() => _session.calls.watching.watch(
    _stream.channelId,
    _stream.authorId,
    streamId: _stream.id,
  );

  Widget _picture(Message stream, WatchedShare? share) {
    final session = _session;
    final watching = session.calls.watching;
    final name = stream.authorName;
    if (stream.isVideo) {
      return VideoView(session: session, video: stream, onList: widget.onList);
    }
    if (stream.streamEndedAt != null) {
      final isMine = stream.authorId == session.account.id;
      return PictureMessage(
        icon: const Icon(Icons.podcasts, size: 40),
        title: '${isMine ? 'You' : name} stopped streaming',
        text: 'The chat stays open. You can find it later under Ended streams.',
        buttons: [
          if (isMine)
            HowItWentButton(
              log: session.streamLog,
              streamId: stream.id,
              title: streamTitle(stream),
            ),
          OutlinedButton(
            onPressed: widget.onList,
            child: const Text('Back to streams'),
          ),
        ],
      );
    }
    if (session.streams.isOnThisDevice(stream)) {
      return PictureMessage(
        icon: Icon(Icons.podcasts, size: 40, color: context.palette.warning),
        title: 'You are streaming',
        text: 'Your screen is sent only while someone watches.',
        buttons: [
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: context.palette.leave,
              foregroundColor: context.palette.onLeave,
            ),
            onPressed: () =>
                attemptCall(context, () => session.streams.stop(stream)),
            child: const Text('Stop streaming'),
          ),
          // On a computer, the panel about the stream is beside it and has the button.
          if (widget.onBack != null)
            ActivitiesButton.besideStream(session: session),
          SizedBox(
            width: 360,
            child: StreamMicrophone(session: session, isInPanel: false),
          ),
        ],
      );
    }
    if (share != null) return WatchedPicture(session: session, share: share);
    final channel = session.loadedChannel(stream.channelId);
    final mayWatch = channel != null && session.mayWatchIn(channel);
    final canWatch = watching.canWatchStream(stream.channelId, stream.id);
    return PictureMessage(
      icon: const Icon(Icons.podcasts, size: 40),
      title: stream.authorId == session.account.id
          ? 'You are streaming on another device'
          : '$name is streaming',
      text: !mayWatch
          ? 'You may read the chat here, but not watch.'
          : canWatch
          ? ''
          : 'The picture is not there right now. It may be starting.',
      buttons: [
        if (mayWatch && canWatch)
          FilledButton(onPressed: _watch, child: const Text('Watch')),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      _session,
      _session.calls.watching.state,
      _session.calls.streaming.state,
      widget.settings,
    ]),
    builder: (context, _) {
      final palette = context.palette;
      final stream = _stream;
      final isEnded = stream.streamEndedAt != null;
      final share = isEnded ? null : watchedStream(_session, stream.id);
      final onlySound = share != null && share.isOnlySound
          ? OnlySoundLine(session: _session, share: share)
          : null;
      // The line has all that is left to do.
      final source = share == null || onlySound != null
          ? null
          : WatchedShareSource(_session, share);
      final others = [
        for (final other in _session.calls.watching.state.value.watched)
          if (other.streamId != stream.id) other,
      ];
      final isPhone = widget.onBack != null;
      final channel = _session.loadedChannel(stream.channelId);
      final isSideOpen =
          isPhone || (widget.settings.choice<bool>(_side) ?? true);
      final about = [
        [
          stream.authorId == _session.account.id ? 'You' : stream.authorName,
          if (channel != null) 'in ${channel.name}',
        ].join(', '),
        if (isEnded) 'Ended ${endedAt(context, stream)}',
      ].join('. ');
      final heading = Container(
        constraints: BoxConstraints(minHeight: palette.headerHeight),
        padding: EdgeInsets.fromLTRB(isPhone ? 8 : palette.inset, 2, 12, 2),
        child: Row(
          children: [
            if (widget.onBack case final onBack?)
              IconButton(
                tooltip: 'Back',
                onPressed: onBack,
                icon: const Icon(Icons.arrow_back),
              ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      streamTitle(stream),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: palette.heading(palette.titleSize),
                    ),
                  ),
                  Text(
                    about,
                    style: TextStyle(fontSize: 14, color: palette.muted),
                  ),
                ],
              ),
            ),
            if (others.isNotEmpty)
              ShowAllButton(onPressed: widget.onShowAll, isSmall: true),
            if (!isSideOpen)
              PredictionOpener(
                session: _session,
                place: (channelId: stream.channelId, streamId: stream.id),
                // It stands above the chat.
                onPressed: () => widget.settings.setChoice(_side, null),
              ),
            if (!isPhone && !isSideOpen)
              TextButton.icon(
                onPressed: () => widget.settings.setChoice(_side, null),
                icon: const Icon(Icons.chat_bubble_outline, size: 18),
                label: const Text('Chat'),
              ),
            if (!isPhone && source != null) StreamButtons(source: source),
          ],
        ),
      );
      const inset = EdgeInsets.fromLTRB(16, 0, 16, 16);
      final inside = _picture(stream, share);
      final picture = onlySound != null
          ? Align(
              alignment: Alignment.topCenter,
              child: SingleChildScrollView(padding: inset, child: onlySound),
            )
          : Padding(
              padding: isPhone ? EdgeInsets.zero : inset,
              child: WithPointing(
                watching: _session.calls.watching,
                share: share,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: palette.code,
                    border: isPhone ? null : Border.all(color: palette.line),
                    borderRadius: isPhone ? null : palette.corners,
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (source == null)
                        inside
                      else
                        StreamPicture(
                          source: source,
                          hasHeading: false,
                          child: inside,
                        ),
                      if (isPhone &&
                          source != null &&
                          (share?.hasPicture ?? false))
                        Align(
                          alignment: Alignment.topRight,
                          child: OverPicture(
                            child: StreamButtons(source: source),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );
      Widget side({VoidCallback? onClose}) =>
          StreamSide(session: _session, stream: stream, onClose: onClose);
      return LayoutBuilder(
        builder: (context, box) {
          final close = isPhone
              ? null
              : () => widget.settings.setChoice(_side, false);
          if (box.maxWidth < 640) {
            // What the chat needs at least, with its tabs and its field.
            final least = 60 + ReadingScope.room(context, 170);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                heading,
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, box) {
                      if (!isSideOpen) return picture;
                      if (onlySound != null) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            ConstrainedBox(
                              constraints: BoxConstraints(
                                maxHeight: max(0, box.maxHeight - least),
                              ),
                              child: SingleChildScrollView(
                                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                                child: onlySound,
                              ),
                            ),
                            Expanded(child: side(onClose: close)),
                          ],
                        );
                      }
                      final height = min(
                        box.maxHeight * 0.42,
                        box.maxHeight - least,
                      );
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // The keyboard can leave no room for both.
                          if (height >= 90)
                            SizedBox(height: height, child: picture),
                          Expanded(child: side(onClose: close)),
                        ],
                      );
                    },
                  ),
                ),
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    heading,
                    Expanded(
                      child: WithSmallTiles(
                        session: _session,
                        shares: others,
                        onLarge: widget.onSelected,
                        child: picture,
                      ),
                    ),
                  ],
                ),
              ),
              if (isSideOpen)
                Container(
                  width: 340,
                  decoration: BoxDecoration(
                    border: Border(left: BorderSide(color: palette.line)),
                  ),
                  child: side(onClose: close),
                ),
            ],
          );
        },
      );
    },
  );
}

/// The chat of a stream, and who watches it. It can stand beside anything.
class StreamSide extends StatefulWidget {
  const StreamSide({
    super.key,
    required this.session,
    required this.stream,
    this.isInWindow = false,
    this.onClose,
  });

  final Session session;
  final Message stream;

  /// Whether it stands in the stream's own window. The app itself can then show anything.
  final bool isInWindow;
  final VoidCallback? onClose;

  @override
  State<StreamSide> createState() => _StreamSideState();
}

class _StreamSideState extends State<StreamSide> {
  bool _showsViewers = false;

  @override
  void initState() {
    super.initState();
    if (widget.isInWindow) widget.session.openInWindow(widget.stream);
  }

  @override
  void dispose() {
    final (session, id) = (widget.session, widget.stream.id);
    // The messages still listen to it now.
    if (widget.isInWindow) scheduleMicrotask(() => session.leaveWindow(id));
    super.dispose();
  }

  Widget _tab(String text, {required bool isOpen, VoidCallback? onPressed}) =>
      Semantics(
        selected: isOpen,
        child: TextButton(
          style: TextButton.styleFrom(
            backgroundColor: isOpen ? context.palette.panel : null,
            foregroundColor: isOpen
                ? context.palette.text
                : context.palette.muted,
          ),
          onPressed: onPressed,
          child: Text(text),
        ),
      );

  Widget _chat() {
    final session = widget.session;
    final thread = widget.isInWindow
        ? session.chatInWindow(widget.stream.id)
        : session.thread;
    final channel = session.loadedChannel(widget.stream.channelId);
    if (thread?.root?.id != widget.stream.id || channel == null) {
      return const Center(child: Text('Loading messages…'));
    }
    return TimelineView(
      key: ObjectKey(thread),
      session: session,
      timeline: thread!,
      channel: channel,
      isInWindow: widget.isInWindow,
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    return ListenableBuilder(
      listenable: Listenable.merge([session, session.calls.watching.state]),
      builder: (context, _) {
        final state = session.calls.watching.state.value;
        final isOwn = state.own?.streamId == widget.stream.id;
        final share = watchedStream(session, widget.stream.id);
        final viewers = isOwn
            ? state.own!.viewers
            : share == null || share.phase == WatchPhase.ended
            ? null
            : share.viewers;
        final showsViewers = _showsViewers && viewers != null;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 8, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 6,
                      children: [
                        _tab(
                          'Chat',
                          isOpen: !showsViewers,
                          onPressed: () =>
                              setState(() => _showsViewers = false),
                        ),
                        if (viewers != null)
                          _tab(
                            'Viewers, ${viewers.length}',
                            isOpen: showsViewers,
                            onPressed: () =>
                                setState(() => _showsViewers = true),
                          ),
                      ],
                    ),
                  ),
                  if (widget.onClose case final onClose?)
                    IconButton(
                      tooltip: 'Close the chat',
                      onPressed: onClose,
                      icon: const Icon(Icons.close),
                    ),
                ],
              ),
            ),
            Expanded(
              child: showsViewers
                  ? ListView(
                      padding: const EdgeInsets.all(20),
                      children: [
                        if (isOwn)
                          OwnViewerRows(session: session)
                        else
                          ViewerRows(
                            checks: session.codeChecks,
                            viewers: viewers,
                          ),
                        const SizedBox(height: 14),
                        Text(
                          'Everyone who can open this picture is in this list. '
                          'Your app checks that, not the server.',
                          style: TextStyle(
                            fontSize: 14,
                            height: 1.5,
                            color: context.palette.muted,
                          ),
                        ),
                      ],
                    )
                  : PredictionAboveChat(
                      session: session,
                      channelId: widget.stream.channelId,
                      streamId: widget.stream.id,
                      chat: _chat(),
                    ),
            ),
          ],
        );
      },
    );
  }
}
