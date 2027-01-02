import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../call/watching.dart';
import '../pointing/pointing_notice.dart';
import '../screens/call_places.dart';
import '../screens/menu_parts.dart';
import '../screens/only_sound.dart';
import '../screens/watch_parts.dart';
import '../screens/watched_share_source.dart';
import '../screens/watching_view.dart';
import '../stream_windows/stream_picture.dart';
import '../theme/reading.dart';
import 'interface_host.dart';

/// Someone who shows their screen in a voice channel, where this person may know of it: in
/// the call there, or with a stream that has the [streamId].
typedef Sharer = ({
  Channel channel,
  String userId,
  String name,
  String? streamId,
});

/// Everyone else who shows something in the voice channels of the server on screen, or only
/// in [channelId].
List<Sharer> sharersOf(InterfaceHost host, {String? channelId}) {
  final session = host.session;
  final me = session.account.id;
  final running =
      session.streams.of(session.serverId)?.running ?? const <Message>[];
  return [
    for (final channel in session.voiceChannels)
      if (channelId == null || channel.id == channelId) ...[
        for (final MapEntry(key: id, value: caller)
            in session.callers(channel.id).entries)
          if (id != me && _shares(caller))
            (
              channel: channel,
              userId: id,
              name: session.nameOf(id),
              streamId: null,
            ),
        // What someone shares in the call can be a stream too.
        for (final stream in running)
          if (stream.channelId == channel.id &&
              stream.authorId != me &&
              !_shares(session.callers(channel.id)[stream.authorId]))
            (
              channel: channel,
              userId: stream.authorId,
              name: stream.authorName,
              streamId: stream.id,
            ),
      ],
  ];
}

bool _shares(Caller? caller) =>
    caller != null && (caller.isSharing || caller.watchGroups.isNotEmpty);

/// Whether "Watch" would do something, as the usual pages see it.
bool mayWatch(InterfaceHost host, Sharer sharer) {
  final watching = host.session.calls.watching;
  return host.session.mayWatchIn(sharer.channel) &&
      switch (sharer.streamId) {
        final id? => watching.canWatchStream(sharer.channel.id, id),
        null => watching.canWatch(sharer.channel.id, sharer.userId),
      };
}

/// Whether a [SceneScreen] has something to show.
bool isWatching(InterfaceHost host, {String? channelId}) =>
    _watched(host, channelId).isNotEmpty;

/// Without those that ended. The app says above the interface why one did.
List<WatchedShare> _watched(InterfaceHost host, String? channelId) => [
  for (final one in host.session.calls.watching.state.value.watched)
    if (one.phase != WatchPhase.ended &&
        (channelId == null || one.channelId == channelId))
      one,
];

/// Lets "Watch" in [child] put a stream on a [SceneScreen] there, in place of opening the
/// usual page. The rest of [CallPlaces] stays.
class WatchesHere extends StatelessWidget {
  const WatchesHere({super.key, required this.host, required this.child});

  final InterfaceHost host;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final places = CallPlaces.of(context);
    return CallPlaces(
      session: places.session,
      priority: places.priority,
      recordings: places.recordings,
      whispers: places.whispers,
      sleepTimer: places.sleepTimer,
      table: places.table,
      settings: places.settings,
      people: places.people,
      openCall: places.openCall,
      openVerified: places.openVerified,
      openSound: places.openSound,
      watch: host.watch,
      openWatched: places.openWatched,
      openStream: places.openStream,
      watchTerminal: places.watchTerminal,
      openSummary: places.openSummary,
      openEvent: places.openEvent,
      openTable: places.openTable,
      sheet: places.sheet,
      guestCall: places.guestCall,
      child: child,
    );
  }
}

/// What this person watches, on a screen that is a part of a scene.
///
/// The picture, and everything that can stand in its place, such as a warning about the
/// device that sends it, are those of the usual page. Where there is no room for those, it
/// shows only a picture that was checked, or a few words, and a press leads to that page. It
/// starts and stops nothing by itself.
class SceneScreen extends StatefulWidget {
  const SceneScreen({
    super.key,
    required this.host,
    this.channelId,
    required this.style,
    required this.whenOff,
  });

  final InterfaceHost host;

  /// Null for everything that they watch, on any server.
  final String? channelId;

  /// Of the line above the picture. It has a size and a colour.
  final TextStyle style;

  /// What is there while they watch nothing.
  final Widget whenOff;

  @override
  State<SceneScreen> createState() => _SceneScreenState();
}

class _SceneScreenState extends State<SceneScreen> {
  late final Watching _watching = widget.host.session.calls.watching;

  /// The one they chose of several, until another one is opened.
  int? _chosen;
  int _newest = 0;
  int? _preferred;

  @override
  void initState() {
    super.initState();
    _watching.state.addListener(_look);
    // It can change what others show, which must not happen while they are made.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _look();
    });
  }

  @override
  void dispose() {
    _watching.state.removeListener(_look);
    super.dispose();
  }

  WatchedShare? _shownOf(List<WatchedShare> all) =>
      all.where((one) => one.id == _chosen).firstOrNull ?? all.lastOrNull;

  /// On a slow connection, the one that they see is the last to pause.
  void _look() {
    final all = _watched(widget.host, widget.channelId);
    if (all.lastOrNull case final last? when last.id > _newest) {
      _newest = last.id;
      _chosen = null;
    }
    final shown = _shownOf(all);
    if (shown?.id == _preferred) return;
    _preferred = shown?.id;
    if (shown != null) _watching.prefer(shown);
  }

  void _choose(WatchedShare share) {
    setState(() => _chosen = share.id);
    _look();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: _watching.state,
    builder: (context, _, _) {
      final all = _watched(widget.host, widget.channelId);
      final shown = _shownOf(all);
      if (shown == null) return widget.whenOff;
      return LayoutBuilder(
        builder: (context, box) {
          final text = ReadingScope.room(context);
          if (box.maxWidth < 280 * text || box.maxHeight < 170 * text) {
            return _small(context, shown);
          }
          return _picture(context, shown, [
            for (final one in all)
              if (one != shown) one,
          ]);
        },
      );
    },
  );

  Widget _small(BuildContext context, WatchedShare share) {
    final open = CallPlaces.of(context).openWatched;
    final status = share.isOnlySound
        ? onlySoundStatus(share)
        : watchStatus(share);
    final isChecked =
        share.hasPicture &&
        share.phase == WatchPhase.watching &&
        !share.isResting;
    return Semantics(
      button: true,
      label: '${screenOf(share)}. $status. Open',
      onTap: open,
      excludeSemantics: true,
      child: InkWell(
        onTap: open,
        child: isChecked
            ? StreamPicture(
                source: WatchedShareSource(widget.host.session, share),
                hasHeading: false,
              )
            : Center(
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Text(
                    '${screenOf(share)}: $status',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: widget.style,
                  ),
                ),
              ),
      ),
    );
  }

  Widget _picture(
    BuildContext context,
    WatchedShare share,
    List<WatchedShare> others,
  ) {
    final host = widget.host;
    final session = host.session;
    final source = WatchedShareSource(session, share);
    bool isWatched(Sharer sharer) => [share, ...others].any(
      (one) =>
          one.channelId == sharer.channel.id && one.userId == sharer.userId,
    );
    final more = [
      for (final one in others)
        MenuRow(
          icon: Icons.visibility_outlined,
          text: screenOf(one),
          onPressed: () => _choose(one),
        ),
      for (final sharer in sharersOf(host, channelId: widget.channelId))
        if (!isWatched(sharer) && mayWatch(host, sharer))
          MenuRow(
            icon: Icons.monitor,
            text: "Watch ${sharer.name}'s screen",
            onPressed: () => _watch(host, sharer),
          ),
      if (others.isNotEmpty)
        MenuRow(
          icon: Icons.grid_view,
          text: 'Show all side by side',
          onPressed: CallPlaces.of(context).openWatched,
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        IconButtonTheme(
          data: IconButtonThemeData(
            style: IconButton.styleFrom(foregroundColor: widget.style.color),
          ),
          child: Row(
            children: [
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  source.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: widget.style,
                ),
              ),
              if (more.isNotEmpty)
                MenuAnchor(
                  menuChildren: more,
                  builder: (context, menu, _) => IconButton(
                    tooltip: 'Other screens',
                    icon: const Icon(Icons.switch_video_outlined),
                    onPressed: () => menu.isOpen ? menu.close() : menu.open(),
                  ),
                ),
              StreamButtons(source: source),
              IconButton(
                tooltip: 'Stop watching ${share.name}',
                icon: const Icon(Icons.close),
                onPressed: () => session.calls.watching.close(share),
              ),
            ],
          ),
        ),
        Expanded(
          child: WithPointing(
            watching: session.calls.watching,
            share: share,
            child: StreamPicture(
              source: source,
              hasHeading: false,
              child: WatchedPicture(session: session, share: share),
            ),
          ),
        ),
      ],
    );
  }
}

/// A line for each of [sharers], with a button to watch. Put it in [WatchesHere], so that
/// the picture comes to the scene.
class SharerLines extends StatelessWidget {
  const SharerLines({
    super.key,
    required this.host,
    required this.sharers,
    required this.style,
  });

  final InterfaceHost host;
  final List<Sharer> sharers;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    spacing: 6,
    children: [
      for (final sharer in sharers)
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          runSpacing: 4,
          children: [
            Text(
              '${sharer.name} ${sharer.streamId == null ? 'shares a screen' : 'streams'}'
              ' in ${sharer.channel.name}',
              textAlign: TextAlign.center,
              style: style,
            ),
            if (sharer.streamId == null)
              WatchButton(
                session: host.session,
                channelId: sharer.channel.id,
                userId: sharer.userId,
              )
            else if (mayWatch(host, sharer))
              OutlinedButton.icon(
                onPressed: () => _watch(host, sharer),
                icon: const Icon(Icons.monitor, size: 15),
                label: Text(
                  'Watch',
                  semanticsLabel: "Watch ${sharer.name}'s stream",
                ),
              ),
          ],
        ),
    ],
  );
}

void _watch(InterfaceHost host, Sharer sharer) =>
    host.watch(sharer.channel.id, sharer.userId, streamId: sharer.streamId);
