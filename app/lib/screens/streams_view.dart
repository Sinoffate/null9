import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../call/share_support.dart';
import '../call/watching.dart';
import '../events/planned_event.dart';
import '../events/stream_plans.dart';
import '../live_alerts/live_follows.dart';
import '../phone_call/making_way.dart';
import '../share_check/share_picks.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../state/streams.dart';
import '../stream_log/summary_parts.dart';
import '../stream_windows/stream_windows.dart';
import '../theme/palette.dart';
import '../theme/reading.dart';
import '../screen_part/part_choice.dart';
import '../ui/share_dialog.dart';
import '../permissions/person_menu.dart';
import 'call_bar.dart';
import 'message_tile.dart' show timeOf;
import 'parts.dart';

/// The voice channels of the server on screen that this person may stream in.
List<Channel> channelsToStreamIn(Session session) {
  final server = session.server;
  if (server == null || server.timedOutUntil != null) return const [];
  return [
    for (final channel in server.channels)
      if (channel.kind == ChannelKind.voice &&
          channel.may('connect') &&
          channel.may('share_screen') &&
          channel.may('start_streams') &&
          !channel.isTakenOut)
        channel,
  ];
}

/// Asks what to stream, and where. Answers with the stream once it has begun. With [plan],
/// its title and channel are filled in.
Future<Message?> startStream(
  BuildContext context,
  Session session,
  Settings settings, {
  PlannedEvent? plan,
}) async {
  final channels = channelsToStreamIn(session);
  final server = session.server;
  if (channels.isEmpty || server == null) return null;
  var channel =
      channels
          .where(
            (one) => one.id == (plan?.channelId ?? session.callChannel?.id),
          )
          .firstOrNull ??
      channels.first;
  final title = TextEditingController(text: plan?.title);
  final tellsFollowers = LiveFollowsScope.isOffered(context);
  try {
    final choice = await showDialog<ShareChoice>(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (context, setState) => ShareDialog(
          calls: session.calls,
          makesWay: MakingWay.isOnIn(settings),
          limits: Session.shareLimitsOf(server.myScreenLimits),
          limitsInWords: limitsInWords(server.myScreenLimits),
          sendTest: session.api.testUpload,
          offersFormats: session.triesLater,
          mayHaveLight: session.triesLater,
          offersPart: session.triesLater,
          coveringIn: session.triesLater ? settings : null,
          startsWithEncoder: encoderIn(settings),
          startsWithPicks: SharePicks.load(settings),
          startsWithSound: sharesSound(settings),
          maySpeak: channel.may('speak'),
          maySendSound: channel.may('share_sound'),
          title: 'Start a stream',
          tellsFollowers: tellsFollowers ? true : null,
          plannedFor: switch (ownPlanAbout(session, channel.id)) {
            final plan? => timeOf(context, plan.startsAt),
            null => null,
          },
          aboutFollowers:
              'They hear of it only if they can see ${channel.name}.',
          button: 'Start streaming',
          header: _About(
            title: title,
            channels: channels,
            channel: channel,
            onChannel: (other) => setState(() => channel = other),
          ),
          whoSeesIt:
              'Those who may join ${channel.name} can watch, and you see everyone '
              'who does. ${session.callChannel == null ? 'You do not join voice, and your microphone stays off.' : 'Your call goes on as before.'}',
        ),
      ),
    );
    if (choice == null || !context.mounted) return null;
    keepEncoder(settings, choice.encoder);
    choice.picks?.save(settings);
    rememberSound(settings, withSound: choice.withSound);
    Message? made;
    await attemptCall(context, () async {
      made = await session.startStream(
        channel,
        title: title.text.trim(),
        source: choice.source,
        frameRate: choice.frameRate,
        width: choice.width,
        height: choice.height,
        maxKbps: choice.maxKbps,
        encoder: (choice.encoder ?? const EncoderChoice()).zooming(
          mayZoom: session.triesLater,
        ),
        withSound: choice.withSound ?? false,
        tellFollowers: choice.tellsFollowers,
        isPlanned: choice.isPlanned,
        pickPart: pickPartOf(context, choice),
      );
    });
    return made;
  } finally {
    // The window is still on its way out, with the field in it.
    unawaited(Future<void>.delayed(const Duration(seconds: 1), title.dispose));
  }
}

class _About extends StatelessWidget {
  const _About({
    required this.title,
    required this.channels,
    required this.channel,
    required this.onChannel,
  });

  final TextEditingController title;
  final List<Channel> channels;
  final Channel channel;
  final ValueChanged<Channel> onChannel;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TextField(
        controller: title,
        autofocus: true,
        maxLength: 100,
        decoration: InputDecoration(
          labelText: 'What are you streaming? (optional)',
          helperText:
              'Everyone who can see ${channel.name} sees the title and the chat, '
              'also those who may not join it.',
          helperMaxLines: 5,
        ),
      ),
      const SizedBox(height: 4),
      DropdownButtonFormField<Channel>(
        initialValue: channel,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Voice channel'),
        items: [
          for (final one in channels)
            DropdownMenuItem(
              value: one,
              child: Text(one.name, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: (one) => onChannel(one!),
      ),
      const SizedBox(height: 12),
    ],
  );
}

/// The streams of the server on screen: those that run, and then those that ended.
class StreamsView extends StatefulWidget {
  const StreamsView({
    super.key,
    required this.session,
    required this.onOpen,
    required this.onWatch,
    required this.onWindow,
    required this.onStart,
    this.start,
  });

  final Session session;

  /// Opens a stream with its chat, and watches nothing.
  final void Function(Message stream) onOpen;

  /// Opens it and starts to watch.
  final void Function(Message stream) onWatch;

  /// Starts to watch in a window of its own.
  final void Function(Message stream) onWindow;

  /// Asks what to show for a stream that the person planned. Null while they can't stream.
  final ValueChanged<PlannedEvent>? onStart;

  /// The button that starts one, where it has no room above.
  final Widget? start;

  @override
  State<StreamsView> createState() => _StreamsViewState();
}

class _StreamsViewState extends State<StreamsView> {
  Session get _session => widget.session;

  /// Has "Started 5 minutes ago" go on.
  late final Timer _clock;
  bool _isBusy = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _clock.cancel();
    super.dispose();
  }

  Future<void> _attempt(Future<void> Function() action) async {
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      await action();
    } on ApiException catch (error) {
      _problem = error.message;
    }
    if (mounted) setState(() => _isBusy = false);
  }

  String _placeOf(Message stream) =>
      _session.loadedChannel(stream.channelId)?.name ??
      'a channel that is gone';

  Widget _card(Message stream) {
    final palette = context.palette;
    final session = _session;
    final watching = session.calls.watching;
    final channel = session.loadedChannel(stream.channelId);
    final isMine = stream.authorId == session.account.id;
    final isWatched = stream.isVideo
        ? session.videos.watchedId == stream.id
        : watching.state.value.watched.any(
            (one) => one.streamId == stream.id && one.phase != WatchPhase.ended,
          );
    final mayWatch =
        channel != null &&
        session.mayWatchIn(channel) &&
        (stream.isVideo
            ? session.hasVideos(stream.channelId)
            : !isMine && watching.canWatchStream(stream.channelId, stream.id));
    final isInVoice = session
        .callers(stream.channelId)
        .containsKey(stream.authorId);
    final hasWindows =
        !stream.isVideo &&
        (StreamWindows.maybeOf(context)?.isSupported ?? false);
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: palette.panel,
        border: Border.all(color: palette.line),
        borderRadius: palette.corners,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 14,
        children: [
          Row(
            spacing: 14,
            children: [
              Avatar(id: stream.authorId, name: stream.authorName, size: 46),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        streamTitle(stream),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: context.palette.heading(18),
                      ),
                    ),
                    Text(
                      '${isMine ? 'You' : stream.authorName}, '
                      'in ${_placeOf(stream)}',
                      style: TextStyle(fontSize: 15, color: palette.muted),
                    ),
                  ],
                ),
              ),
              if (!isMine)
                PersonMenu(
                  session: session,
                  userId: stream.authorId,
                  call: channel,
                ),
            ],
          ),
          Text(
            '${stream.isVideo
                ? 'A video to watch together'
                : isInVoice
                ? 'In voice too'
                : 'Not in voice'}. '
            'Started ${_ago(stream.createdAt)}.',
            style: TextStyle(fontSize: 15, color: palette.muted),
          ),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              if (isMine && !stream.isVideo)
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: palette.leave,
                    foregroundColor: palette.onLeave,
                  ),
                  onPressed: _isBusy
                      ? null
                      : () => _attempt(() => session.streams.stop(stream)),
                  child: const Text('Stop streaming'),
                )
              else if (mayWatch || isWatched) ...[
                FilledButton(
                  onPressed: () => widget.onWatch(stream),
                  child: Text(
                    isWatched ? 'Watching' : 'Watch',
                    semanticsLabel: isWatched
                        ? 'Watching ${streamTitle(stream)}'
                        : 'Watch ${streamTitle(stream)}',
                  ),
                ),
                if (hasWindows)
                  OutlinedButton(
                    onPressed: () => widget.onWindow(stream),
                    child: Text(
                      'Open in a window',
                      semanticsLabel: 'Open ${streamTitle(stream)} in a window',
                    ),
                  ),
              ],
              if (isMine && stream.isVideo)
                OutlinedButton(
                  onPressed: _isBusy
                      ? null
                      : () => _attempt(() => session.streams.stop(stream)),
                  child: const Text('End the video'),
                ),
              OutlinedButton.icon(
                onPressed: () => widget.onOpen(stream),
                icon: const Icon(Icons.chat_bubble_outline, size: 18),
                label: Text(
                  'Chat',
                  semanticsLabel: 'Chat of ${streamTitle(stream)}',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _ended(Message stream, double width) {
    final palette = context.palette;
    final isNarrow = width < ReadingScope.room(context, 480);
    final log = _session.streamLog;
    final chat = OutlinedButton.icon(
      onPressed: () => widget.onOpen(stream),
      icon: const Icon(Icons.chat_bubble_outline, size: 16),
      label: Text(
        stream.replyCount == 1 ? '1 message' : '${stream.replyCount} messages',
        semanticsLabel:
            'Chat of ${streamTitle(stream)}, ${stream.replyCount} messages',
      ),
    );
    final buttons = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        if (log?.find(stream.id) != null)
          HowItWentButton(
            log: log,
            streamId: stream.id,
            title: streamTitle(stream),
          ),
        chat,
      ],
    );
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: palette.line)),
      ),
      child: Row(
        spacing: 14,
        children: [
          Avatar(id: stream.authorId, name: stream.authorName),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Text(
                  stream.isDeleted
                      ? 'The title was deleted'
                      : streamTitle(stream),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  '${stream.authorId == _session.account.id ? 'You' : stream.authorName}, '
                  'in ${_placeOf(stream)}. Ended ${endedAt(context, stream)}.',
                  style: TextStyle(fontSize: 14, color: palette.muted),
                ),
                if (isNarrow) buttons,
              ],
            ),
          ),
          if (!isNarrow) buttons,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      _session,
      _session.events,
      _session.videos,
      _session.calls.watching.state,
      _session.calls.streaming.state,
    ]),
    builder: (context, _) {
      final palette = context.palette;
      final list = _session.streams.of(_session.serverId);
      if (list == null) return const Center(child: Text('Loading streams…'));
      // Channels can go, or become hidden, before the list is loaded again.
      bool isHere(Message stream) =>
          _session.loadedChannel(stream.channelId) != null;
      final running = list.running.where(isHere).toList();
      final ended = list.ended.where(isHere).toList();
      return ListView(
        padding: context.palette.page(),
        children: [
          if (widget.start case final start?)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: start,
              ),
            ),
          if (_problem case final problem?) Note(text: problem),
          if (running.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                'Nobody streams right now.',
                style: TextStyle(fontSize: 16, color: palette.muted),
              ),
            )
          else
            LayoutBuilder(
              builder: (context, box) {
                final columns = box.maxWidth >= 760 ? 2 : 1;
                final width = (box.maxWidth - 16 * (columns - 1)) / columns;
                return Wrap(
                  spacing: 16,
                  runSpacing: 16,
                  children: [
                    for (final stream in running)
                      SizedBox(
                        key: ValueKey(stream.id),
                        width: width,
                        child: _card(stream),
                      ),
                  ],
                );
              },
            ),
          StreamPlans(
            session: _session,
            onStart: _session.calls.streaming.state.value.isOn
                ? null
                : widget.onStart,
            hasButton: widget.start != null,
          ),
          if (ended.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(0, 32, 0, 12),
              child: Semantics(
                header: true,
                child: Text(
                  'Ended streams',
                  style: context.palette.heading(18),
                ),
              ),
            ),
            LayoutBuilder(
              builder: (context, box) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final stream in ended) _ended(stream, box.maxWidth),
                ],
              ),
            ),
          ],
          if (list.hasMore)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: OutlinedButton(
                onPressed: _isBusy
                    ? null
                    : () => _attempt(
                        () => _session.streams.loadOlder(_session.serverId!),
                      ),
                child: const Text('Show older'),
              ),
            ),
        ],
      );
    },
  );
}

String _ago(DateTime time) {
  final passed = DateTime.now().difference(time);
  String of(int count, String unit) =>
      '$count $unit${count == 1 ? '' : 's'} ago';
  return passed.inMinutes < 1
      ? 'just now'
      : passed.inHours < 1
      ? of(passed.inMinutes, 'minute')
      : passed.inDays < 1
      ? of(passed.inHours, 'hour')
      : of(passed.inDays, 'day');
}

/// When a stream ended, to go after "Ended", such as "at 14:31".
String endedAt(BuildContext context, Message stream) {
  final time = stream.streamEndedAt!;
  final words = MaterialLocalizations.of(context);
  final now = DateTime.now();
  final at =
      'at ${words.formatTimeOfDay(TimeOfDay.fromDateTime(time), alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context))}';
  return DateUtils.isSameDay(time, now)
      ? at
      : DateUtils.isSameDay(time, DateTime(now.year, now.month, now.day - 1))
      ? 'yesterday $at'
      : 'on ${words.formatMediumDate(time)} $at';
}
