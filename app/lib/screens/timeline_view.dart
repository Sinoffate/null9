import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../ai/ai_messages.dart';
import '../ai/ai_signs.dart';
import '../ai/models.dart';
import '../permissions/ranks.dart';
import '../api/models.dart';
import '../api/null9_api.dart';
import '../events/event_post.dart';
import '../events/planned_event.dart';
import '../files/outgoing_file.dart';
import '../message_body/message_controller.dart';
import '../message_body/message_copying.dart';
import '../gifs/gif_chooser.dart';
import '../gifs/gif_picture.dart';
import '../reactions/reaction_dialogs.dart';
import '../files/attach_files.dart';
import '../files/line_link.dart' show countText;
import '../forms/form_line.dart';
import '../permissions/navigation.dart';
import '../permissions/lockdown.dart';
import '../permissions/timeouts.dart';
import '../short_commands/short_command_window.dart';
import '../state/line_writer.dart';
import '../state/session.dart';
import '../state/slow_wait.dart';
import '../state/timeline.dart';
import '../stream_windows/stream_windows.dart';
import '../tabletop/dice.dart';
import '../theme/palette.dart';
import '../theme/reading.dart';
import '../tour/tour.dart';
import '../voice_messages/record_voice.dart';
import '../voice_messages/voice_draft.dart';
import '../voice_messages/voice_player.dart';
import '../voice_messages/voice_message_scope.dart';
import 'call_places.dart';
import 'mention_picker.dart';
import 'mentions.dart';
import 'message_tile.dart';
import 'parts.dart';
import '../free_times/ask_window.dart';
import '../free_times/free_view.dart';
import '../free_times/free_window.dart';
import '../game_votes/game_vote.dart';
import '../game_votes/vote_view.dart';
import '../game_votes/vote_window.dart';
import '../polls/poll_view.dart';
import '../polls/poll_window.dart';
import '../incidents/incidents_scope.dart';
import '../incidents/open_window.dart';
import '../incidents/over_line.dart';
import '../tasks/tasks_view.dart';
import '../counters/counter_windows.dart';
import 'pins_view.dart';
import '../decisions/decision_window.dart';
import '../decisions/decision_words.dart';
import '../decisions/decisions_scope.dart';
import 'resting_cursor.dart';
import 'steady_list.dart';
import 'slow_mode.dart';
import 'typing_sign.dart';

/// Lets an interface change how the messages below it look, without the field to write in.
class MessagesFrame extends InheritedWidget {
  const MessagesFrame({super.key, required this.wrap, required super.child});

  /// Has to answer the same kinds of widgets every time, or the messages lose their place.
  final Widget Function(Widget messages) wrap;

  static Widget _around(BuildContext context, Widget messages) =>
      context.dependOnInheritedWidgetOfExactType<MessagesFrame>()?.wrap(
        messages,
      ) ??
      messages;

  @override
  bool updateShouldNotify(MessagesFrame old) => old.wrap != wrap;
}

/// The messages of a channel or a thread, and the box to write in.
class TimelineView extends StatefulWidget {
  const TimelineView({
    super.key,
    required this.session,
    required this.timeline,
    required this.channel,
    this.whenEmpty,
    this.isInWindow = false,
    this.writer,
    this.onJoin,
  });

  final Session session;
  final Timeline timeline;
  final Channel channel;

  /// Shown instead of messages while there are none.
  final Widget? whenEmpty;

  /// Whether it stands beside a stream in a window of its own.
  final bool isInWindow;

  /// Where messages are written, if that is not here.
  final LineWriter? writer;

  /// Joins the call of an event that was posted here.
  final ValueChanged<Channel>? onJoin;

  @override
  State<TimelineView> createState() => _TimelineViewState();
}

class _TimelineViewState extends State<TimelineView>
    with WidgetsBindingObserver {
  final _scroll = ScrollController();
  late final _text =
      widget.writer?.text ??
      MessageController(
        text: widget.timeline.draft,
        triesLater: () => _session.triesLater,
      );
  late final _writing = widget.writer?.focus ?? FocusNode();

  /// How many messages were on their way at the last change.
  late int _pendingBefore = _timeline.pending.length;

  /// The newest message shown while someone reads further up. Newer ones wait,
  /// so that nothing moves under their eyes.
  int? _heldAt;

  /// What was asked for, if this shows the messages around one. The list grows
  /// to both sides of it, so that nothing moves.
  Message? _target;
  static const _olderKey = ValueKey('older');

  /// The messages on screen, each with what it was built from. Flutter skips a widget that
  /// is the same object as before, and most changes in the app touch no message.
  final Map<String, (Object, MessageTile)> _tiles = {};
  Object? _tilesFrom;

  /// Everything outside a message that [MessageTile] and [_tile] read, but for what reaches
  /// them through the context. What changes here must be another object, not an edited one.
  Object? get _aroundTiles {
    final server = _session.server;
    return (
      _session,
      _timeline,
      _session.membersState,
      server?.id,
      server?.name,
      server?.ownerId,
      server?.permissions,
      server?.ai,
      _session.triesLater,
      server?.roles,
      _session.emojiIn(widget.channel.id),
      _session.triesLater,
      widget.channel.permissions,
      // It depends on every channel and group.
      _session.mayOpen(const WhyPlace()),
      PinsScope.of(context) == null,
      _session.triesLater,
      DecisionsScope.of(context) == null,
      _session.showsPolls,
      _session.showsLinkPreviews,
      server?.hasLinkPreviews,
      _session.showsFreeTimes,
      server?.timedOutUntil,
      _session.showsForms,
      _session.hasTasks(widget.channel),
      _session.tasks.of(widget.channel.id),
      _session.shortCommands == null,
      _session.incidentOf(widget.channel),
      IncidentsScope.of(context) == null,
      _session.showsGameNews,
      _session.mayOpen(const GameNewsPlace()),
    );
  }

  bool _watchesTasks = false;

  /// Keeps the tasks of the channel up to date while someone can see them.
  void _watchTasks() {
    final watches = _session.hasTasks(widget.channel);
    if (watches == _watchesTasks) return;
    _watchesTasks = watches;
    final id = widget.channel.id;
    watches ? _session.tasks.show(id) : _session.tasks.hide(id);
  }

  void _dropOldTiles() {
    final from = _aroundTiles;
    // Those that were scrolled away stay here, so start over now and then.
    if (from == _tilesFrom && _tiles.length < 200) return;
    _tilesFrom = from;
    _tiles.clear();
  }

  Session get _session => widget.session;
  Timeline get _timeline => widget.timeline;
  bool get _isThread => _timeline.root != null;

  /// The events posted here. They are not messages, so each stands below the message before it.
  List<PlannedEvent> get _posts =>
      _isThread ? const [] : _session.eventsPostedIn(widget.channel.id);

  int get _newestSeq => max(
    _timeline.messages.lastOrNull?.seq ?? 0,
    _posts.lastOrNull?.post?.seq ?? 0,
  );

  /// Why the AI did not take the question that is in the field again.
  ApiException? _refusal;

  /// Plays the voice messages here.
  VoicePlayer? _player;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scroll.addListener(_onScroll);
    if (widget.writer == null) {
      _text.addListener(() => _timeline.draft = _text.text);
    }
    _timeline.addListener(_onChange);
    _session.events.addListener(_onChange);
    _onChange();
  }

  /// How far from the newest message somebody can be and still be looking at it.
  static const _low = 80.0;

  /// Whether the end of the list is on screen.
  bool get _isLow =>
      !_scroll.hasClients ||
      _scroll.position.pixels - _scroll.position.minScrollExtent <= _low;

  /// Whether the person is looking at the newest message.
  bool get _isAtNewest {
    final state = WidgetsBinding.instance.lifecycleState;
    final windows = StreamWindows.maybeOf(context);
    final isInStream = windows?.hasFocus ?? false;
    final isLooking = widget.isInWindow
        // A phone has no windows, and fills its screen with the stream.
        ? isInStream || !(windows?.isSupported ?? false)
        : (state == null || state == AppLifecycleState.resumed) &&
              // Someone who watches a stream in its own window may not see this one.
              !isInStream;
    return isLooking && _heldAt == null && !_timeline.hasNewer && _isLow;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (widget.writer == null) _session.typing.stopped(_timeline);
    _session.inView.remove(_timeline);
    if (_watchesTasks) _session.tasks.hide(widget.channel.id);
    _timeline.removeListener(_onChange);
    _session.events.removeListener(_onChange);
    if (_player case final player?
        when _timeline.messages.any(
          (message) => message.files.any((file) => file.id == player.playing),
        )) {
      // Others may listen to it, and can't be built again right now.
      scheduleMicrotask(player.pause);
    }
    _scroll.dispose();
    if (widget.writer == null) {
      _text.dispose();
      _writing.dispose();
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _markRead();

  /// Also when a window with a stream gets the keyboard, or loses it.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _player = VoiceMessageScope.of(context)?.player;
    WidgetsBinding.instance.addPostFrameCallback((_) => _markRead());
  }

  void _onChange() {
    final isMoved = _timeline.target != _target;
    if (isMoved) {
      _target = _timeline.target;
      _heldAt = null;
    }
    final pending = _timeline.pending.length;
    // Written somewhere else, so nothing here has gone to the newest message.
    final isSent = widget.writer != null && pending > _pendingBefore;
    _pendingBefore = pending;
    if (_timeline.refused case final refused?) {
      _timeline.refused = null;
      // Building may be under way, and the field belongs to another part of the app.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _takeBack(refused.message);
        setState(() => _refusal = refused.error);
      });
    }
    if (mounted) setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _timeline.takeSlowed().forEach(_writeAgain);
      if (isMoved && _scroll.hasClients) {
        // Leaves room to see a little of what came after.
        final low = _scroll.position.minScrollExtent;
        _scroll.jumpTo(_target == null ? 0 : max(low, -200));
      }
      if (isSent) _toNewest();
      _markRead();
      // A short page may leave no room to scroll for more.
      if (_scroll.hasClients) _onScroll();
    });
  }

  void _markRead() {
    if (!mounted) return;
    if (_isAtNewest) {
      _session.inView.add(_timeline);
      _session.markRead(_timeline);
      if (!_isThread) unawaited(_session.seeIncident(widget.channel));
    } else {
      _session.inView.remove(_timeline);
    }
  }

  void _onScroll() {
    final position = _scroll.position;
    if (position.extentAfter < 600) unawaited(_timeline.loadOlder());
    if (_target != null) {
      if (position.extentBefore < 600) unawaited(_timeline.loadNewer());
      setState(() {});
      return _markRead();
    }
    final isReadingBack = position.pixels > _low;
    if (isReadingBack == (_heldAt != null)) return;
    setState(() {
      _heldAt = isReadingBack ? _newestSeq : null;
    });
    _markRead();
  }

  void _toNewest() {
    setState(() => _heldAt = _target = null);
    _timeline.target = null;
    if (_timeline.hasNewer) unawaited(_timeline.load());
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _markRead();
  }

  void _send() {
    if (takeTimeCommand(context, _text)) return _writing.requestFocus();
    unawaited(_sendWritten());
  }

  Future<void> _sendWritten() async {
    if (!await mayAskAi(context, _session, _timeline, _text) || !mounted) {
      return;
    }
    if (!sendWritten(_session, _timeline, _text)) return;
    setState(() => _refusal = null);
    _toNewest();
    _writing.requestFocus();
  }

  void _sendGif(ServerGif gif) {
    final file = gifToSend(_session.api, gif);
    if (_timeline.wait.isOn) {
      // It goes with the next message, like any other file.
      final files = _timeline.draftFiles;
      files.value = [...files.value, file];
      return;
    }
    unawaited(_timeline.send('', files: [file], comesBack: true));
  }

  Future<void> _makePoll() async {
    if (await makePoll(context, _session, _timeline) && mounted) _toNewest();
  }

  Future<void> _findTime() async {
    final isSent = await askForFreeTimes(context, _session, _timeline);
    if (isSent && mounted) _toNewest();
  }

  Future<void> _planGameNight() async {
    final sent = await planGameNight(
      context,
      _session,
      channelId: widget.channel.id,
    );
    if (sent != null && mounted) _toNewest();
  }

  void _takeBack(PendingMessage message) {
    _timeline.discard(message);
    _writeAgain(message);
    _writing.requestFocus();
  }

  /// Puts [message] back to where it was written, before what was written since.
  void _writeAgain(PendingMessage message) {
    final text = readMentions(message.body, _session.usernameOf);
    _text.text = [
      if (text.isNotEmpty) text,
      if (_text.text.isNotEmpty) _text.text,
    ].join('\n');
    final files = _timeline.draftFiles;
    files.value = [...message.files, ...files.value];
  }

  Future<void> _attempt(Future<void> Function() action) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await action();
    } on ApiException catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(error.message)));
    }
  }

  Future<void> _edit(Message message) async {
    await showCallWindow<void>(
      context,
      EditDialog(
        session: _session,
        channelId: widget.channel.id,
        text: readMentions(message.body, _session.usernameOf),
        mayBeEmpty: message.files.isNotEmpty,
        onSave: (text) async {
          final body = writeMentions(
            text,
            mentionable(_session, widget.channel),
          );
          if (body == message.body) return;
          _timeline.apply(await _session.api.edit(message.id, body));
        },
      ),
    );
  }

  /// How many answers of the AI go along with [message]. Null if the server did not say.
  Future<int?> _answersOf(Message message) async {
    try {
      return await _session.api.ai.answersOf(message.channelId, [message.id]);
    } on ApiException catch (error) {
      // A server that is too old to say has no answers. Without a model, there may be old ones.
      return error.problem == ApiProblem.notFound ? 0 : null;
    }
  }

  Future<void> _delete(Message message) async {
    final answers = await _answersOf(message);
    if (!mounted) return;
    final isAnswer = message.kind == MessageKind.aiAnswer;
    final isSure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(isAnswer ? 'Delete this answer?' : 'Delete this message?'),
        content: Text(switch (answers) {
          0 => 'It is erased for everyone at once.',
          null =>
            'It is erased for everyone at once. If the AI was given it, the '
                'answers that may repeat it are deleted too.',
          1 =>
            'The AI was given it, so 1 answer that may repeat it is deleted too. '
                'They are erased for everyone at once.',
          _ =>
            'The AI was given it, so $answers answers that may repeat it are '
                'deleted too. They are erased for everyone at once.',
        }),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Keep it'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: context.palette.leave,
              foregroundColor: context.palette.onLeave,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(switch (answers) {
              0 || null => 'Delete',
              1 => 'Delete both',
              _ => 'Delete all ${answers + 1}',
            }),
          ),
        ],
      ),
    );
    if (isSure != true || !mounted) return;
    // The live update takes it off the screen.
    await _attempt(() => _session.api.delete(message.id));
  }

  Widget _tile(
    Message message, {
    bool isInThread = false,
    bool follows = false,
  }) {
    final from = (message, follows);
    if (_tiles[message.id] case (final old, final tile) when old == from) {
      return tile;
    }
    final isMine = message.authorId == _session.account.id;
    final isPerson = message.kind == MessageKind.person;
    final askedIt = message.aiAnswer?.askedBy == _session.account.id;
    final tile = MessageTile(
      key: ValueKey(message.id),
      session: _session,
      message: message,
      isInThread: isInThread,
      follows: follows,
      mayReact: message.kind.isPost && widget.channel.may('add_reactions'),
      mayModerate: widget.channel.may('remove_reactions'),
      mayStopAi: widget.channel.may('manage_messages'),
      onReact: (emoji, {required reacted, customId}) => unawaited(
        _attempt(
          () async => _timeline.apply(
            await _session.api.react(
              message.id,
              emoji,
              reacted: reacted,
              customId: customId,
            ),
          ),
        ),
      ),
      // The votes would stand for something else then, and nothing would check a form.
      onEdit:
          isMine &&
              !message.isSavedCopy &&
              message.poll == null &&
              message.freeTimes == null &&
              message.gameVote == null &&
              message.form == null &&
              message.roll == null &&
              message.writeUp == null
          ? () => _edit(message)
          : null,
      onShowFreeList:
          _session.showsFreeTimes &&
              message.freeTimes?.areAnswersDeleted == false
          ? () => unawaited(
              showFreeTimes(context, _session, message, isList: true),
            )
          : null,
      onTakeFreeBack:
          _session.showsFreeTimes && (message.freeTimes?.isMine ?? false)
          ? () => unawaited(takeFreeTimesBack(context, _session, message))
          : null,
      onEndPoll: isMine && _session.showsPolls && message.poll?.isOver == false
          ? () => unawaited(endPoll(context, _session, message.id))
          : null,
      onEndGameVote:
          isMine &&
              _session.showsGameVotes &&
              message.gameVote?.state == VoteState.open
          ? () => unawaited(endGameVote(context, _session, message.id))
          : null,
      onTakeMineOut:
          _session.triesLater &&
              (message.celebration?.isAbout(_session.account.id) ?? false)
          ? () => unawaited(
              _attempt(() => _session.api.celebrations.takeOut(message.id)),
            )
          : null,
      onPin: isPerson && PinsScope.of(context) != null && mayPin(widget.channel)
          ? () => unawaited(
              setPinned(context, _session, message, pinned: !message.isPinned),
            )
          : null,
      onChangeNews: message.news == null
          ? null
          : switch (ServerNavigation.maybeOf(context)) {
              final open? when _session.mayOpen(const GameNewsPlace()) =>
                () => open(const GameNewsPlace()),
              _ => null,
            },
      onDecide:
          isPerson &&
              DecisionsScope.of(context) != null &&
              mayDecide(widget.channel) &&
              !message.isStream &&
              !message.isSavedCopy
          ? () => unawaited(
              askWhatWasDecided(context, _session, widget.channel, message),
            )
          : null,
      onAddToTimeline:
          !message.isInTimeline &&
              !message.isSavedCopy &&
              _session.incidentOf(widget.channel)?.isOver == false &&
              widget.channel.may('send_messages')
          ? () => unawaited(
              _attempt(
                () => _session.incidents.addMessage(
                  widget.channel.incident!.id,
                  message.id,
                ),
              ),
            )
          : null,
      onMakeTask:
          !message.isSavedCopy &&
              isPerson &&
              _session.hasTasks(widget.channel) &&
              mayChangeTasks(widget.channel)
          ? () => unawaited(
              makeTaskIn(context, _session, widget.channel, message: message),
            )
          : null,
      onShowTask: switch (_session.tasks
          .of(widget.channel.id)
          ?.of(message.id)) {
        final task? when _session.hasTasks(widget.channel) =>
          () => TasksScope.of(context)?.call(widget.channel, taskId: task.id),
        _ => null,
      },
      onSaveCommand: switch (_session.shortCommands) {
        final commands?
            when isMine &&
                !message.isSavedCopy &&
                message.body.trim().isNotEmpty &&
                message.poll == null &&
                message.freeTimes == null &&
                message.gameVote == null &&
                message.form == null =>
          () => unawaited(
            editShortCommand(
              context,
              commands,
              text: readMentions(message.body, _session.usernameOf),
            ),
          ),
        _ => null,
      },
      onDelete:
          !message.isSavedCopy &&
              (isMine ||
                  askedIt ||
                  (message.kind.isPost ||
                          message.kind == MessageKind.aiAnswer) &&
                      widget.channel.may('manage_messages'))
          ? () => _delete(message)
          : null,
    );
    _tiles[message.id] = (from, tile);
    return tile;
  }

  Widget _messages() {
    _dropOldTiles();
    final palette = context.palette;
    final held = _heldAt;
    final shown = [
      for (final message in _timeline.messages)
        if (held == null || message.seq <= held) message,
    ];
    final pending = held == null && !_timeline.hasNewer
        ? _timeline.pending
        : const <PendingMessage>[];
    final root = _timeline.root;
    final posts = [
      for (final event in _posts)
        if (held == null || event.post!.seq <= held) event,
    ];

    /// Those after the message at [at] of [shown], and before the next one.
    List<PlannedEvent> postsAfter(int at) {
      final isLast = at == shown.length - 1;
      if (isLast ? _timeline.hasNewer : at < 0 && _timeline.hasOlder) {
        return const [];
      }
      final from = at < 0 ? 0 : shown[at].seq;
      return [
        for (final event in posts)
          if (event.post!.seq > from &&
              (isLast || event.post!.seq < shown[at + 1].seq))
            event,
      ];
    }

    Widget cards(List<PlannedEvent> posts) => Column(
      children: [
        for (final event in posts)
          Padding(
            key: ValueKey(event.id),
            padding: EdgeInsets.only(top: palette.gap),
            child: EventPost(
              session: _session,
              event: event,
              onJoin: widget.onJoin,
            ),
          ),
      ],
    );
    final first = postsAfter(-1);
    // The page of a stream has its title already.
    final hasTop = root != null || _timeline.hasOlder || first.isNotEmpty;
    final count = pending.length + shown.length;
    final target = _target;
    // What came after the target goes on the other side of the center.
    final newer = target == null
        ? 0
        : pending.length +
              shown.where((message) => message.seq > target.seq).length;
    final inset = _isThread
        ? context.palette.threadInset
        : context.palette.inset;

    Widget tryAgain(ApiException problem, VoidCallback retry) => Note(
      text: problem.message,
      action: OutlinedButton(onPressed: retry, child: const Text('Try again')),
    );
    final followers = _followers(
      shown,
      pending,
      target,
      ownId: _session.account.id,
    );
    if (posts.isNotEmpty) {
      for (var at = -1; at < shown.length; at++) {
        if (postsAfter(at).isEmpty) continue;
        followers.remove(
          at + 1 < shown.length ? shown[at + 1] : pending.firstOrNull,
        );
      }
    }
    // Without this, a new message would give every other one a new place, and Flutter would
    // make them all again.
    late final places = {
      for (final (at, message) in pending.reversed.indexed) message.nonce: at,
      for (final (at, message) in shown.reversed.indexed)
        message.id: pending.length + at,
    };
    int? placeOf(Key key) => places[(key as ValueKey<String>).value];
    Widget item(int index) {
      EdgeInsets gap(Object message) => EdgeInsets.only(
        top: followers.contains(message) ? palette.smallGap : palette.gap,
      );
      if (index == count) {
        if (_timeline.olderProblem case final problem?) {
          return tryAgain(problem, _timeline.retryOlder);
        }
        if (_timeline.hasOlder) {
          return const Center(child: Text('Loading older messages…'));
        }
        if (root == null) return cards(first);
        if (root.isStream) return const _AboutChat();
        return _ThreadTop(
          count: _timeline.messages.length,
          child: _timeline.marked.contains(root.id)
              ? FoundMessage(child: _tile(root, isInThread: true))
              : _tile(root, isInThread: true),
        );
      }
      if (index < pending.length) {
        final message = pending[pending.length - 1 - index];
        return Padding(
          key: ValueKey(message.nonce),
          padding: gap(message),
          child: PendingTile(
            follows: followers.contains(message),
            session: _session,
            message: message,
            onRetry: () => _timeline.retry(message),
            onTakeBack: () => _takeBack(message),
          ),
        );
      }
      final at = shown.length - 1 - (index - pending.length);
      final message = shown[at];
      final startsDay =
          !_isThread &&
          (at == 0 ||
              !DateUtils.isSameDay(shown[at - 1].createdAt, message.createdAt));
      return Padding(
        key: ValueKey(message.id),
        padding: gap(message),
        child: Column(
          children: [
            if (startsDay) DayLine(message.createdAt),
            if (message.id == target?.id ||
                _timeline.marked.contains(message.id))
              FoundMessage(child: _tile(message, isInThread: _isThread))
            else if (_session.triesLater &&
                message.isSavedCopy &&
                !message.isDeleted &&
                message.replyCount == 0 &&
                message.reactions.isEmpty)
              SavedCopyLine(message)
            else
              _tile(
                message,
                isInThread: _isThread,
                follows: followers.contains(message),
              ),
            if (posts.isNotEmpty) cards(postsAfter(at)),
          ],
        ),
      );
    }

    return CustomScrollView(
      controller: _scroll,
      reverse: true,
      center: _olderKey,
      slivers: [
        if (target != null)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(inset, 0, inset, 16),
            sliver: SliverList.builder(
              itemCount: newer + (_timeline.hasNewer ? 1 : 0),
              findChildIndexCallback: (key) => switch (placeOf(key)) {
                final at? when at < newer => newer - 1 - at,
                _ => null,
              },
              // This side grows downwards, from the target on.
              itemBuilder: (context, index) => index < newer
                  ? item(newer - 1 - index)
                  : switch (_timeline.newerProblem) {
                      final problem? => tryAgain(problem, _timeline.retryNewer),
                      null => const Center(
                        child: Text('Loading newer messages…'),
                      ),
                    },
            ),
          ),
        SliverPadding(
          key: _olderKey,
          padding: EdgeInsets.fromLTRB(
            inset,
            16,
            inset,
            target == null ? 16 : 0,
          ),
          sliver: SteadyList.builder(
            // Below the padding, which [_isLow] counts.
            from: _low - 16,
            itemCount: count - newer + (hasTop ? 1 : 0),
            findChildIndexCallback: (key) => switch (placeOf(key)) {
              final at? when at >= newer => at - newer,
              _ => null,
            },
            itemBuilder: (context, index) => item(newer + index),
          ),
        ),
      ],
    );
  }

  Widget _body() {
    if (!_timeline.isLoaded) {
      final problem = _timeline.problem;
      return Center(
        child: problem == null
            ? const Text('Loading messages…')
            : Padding(
                padding: EdgeInsets.all(context.palette.inset),
                child: Note(
                  text: problem.message,
                  action: OutlinedButton(
                    onPressed: _timeline.load,
                    child: const Text('Try again'),
                  ),
                ),
              ),
      );
    }
    final isEmpty =
        _timeline.messages.isEmpty &&
        _timeline.pending.isEmpty &&
        _posts.isEmpty;
    if (isEmpty && !_isThread) {
      return Center(
        child:
            widget.whenEmpty ??
            Text(
              'Nothing here yet.',
              style: TextStyle(fontSize: 16, color: context.palette.muted),
            ),
      );
    }
    return MessagesFrame._around(
      context,
      SelectionArea(child: CopiedMessages(child: _messages())),
    );
  }

  /// Says how long slow mode still lasts.
  Widget _slowLine({bool isAlone = true}) => ListenableBuilder(
    listenable: Listenable.merge([
      _text,
      _timeline.draftFiles,
      _timeline.voiceDraft,
    ]),
    builder: (_, _) => SlowLine(
      wait: _timeline.wait,
      hasDraft:
          _text.text.trim().isNotEmpty ||
          _timeline.draftFiles.value.isNotEmpty ||
          _timeline.voiceDraft.value != null,
      padding: isAlone
          ? const EdgeInsets.only(left: 4, bottom: 6)
          : EdgeInsets.zero,
    ),
  );

  @override
  Widget build(BuildContext context) {
    _watchTasks();
    final held = _heldAt;
    final hasNewer = held != null && _newestSeq > held;
    final isAway =
        held != null || (_target != null && (_timeline.hasNewer || !_isLow));
    final inset = _isThread
        ? context.palette.threadInset
        : context.palette.inset;
    final channel = widget.channel;
    final hasForms = !_isThread && _session.formsOf(channel).isNotEmpty;
    final needsForm = hasForms && _session.needsForm(channel);
    return Column(
      children: [
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(child: _body()),
              if (isAway)
                Positioned(
                  left: 8,
                  right: 8,
                  bottom: 8,
                  child: Center(
                    child: FilledButton.icon(
                      onPressed: _toNewest,
                      icon: const Icon(Icons.arrow_downward),
                      label: Text(hasNewer ? 'New messages' : 'To the newest'),
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (widget.writer == null && hasForms && !needsForm)
          Padding(
            padding: EdgeInsets.fromLTRB(inset, 0, inset, 8),
            child: FormLine(
              session: _session,
              channel: channel,
              timeline: _timeline,
              slowLine: _slowLine(isAlone: false),
              onSent: _toNewest,
            ),
          ),
        if (_timeline.marked.isNotEmpty)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: inset),
            child: AiMarkedNote(_timeline),
          ),
        if (_session.aiIn(widget.channel) case final ai? when _isThread)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: inset),
            child: AiThreadSign(ai: ai, channel: widget.channel),
          ),
        if (_refusal case final refusal?)
          Padding(
            padding: EdgeInsets.fromLTRB(inset, 0, inset, 8),
            child: AiRefusal(refusal),
          ),
        if (widget.writer == null)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: inset),
            child: widget.channel.may('send_messages')
                ? TourTarget(
                    // On a phone, the list of channels has it.
                    stop: _isThread ? null : TourStop.write,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (!hasForms || needsForm) _slowLine(),
                        VoiceBar.of(
                          _timeline,
                          onSent: _toNewest,
                          orElse: needsForm
                              ? FormNeeded(
                                  session: _session,
                                  channel: channel,
                                  onSent: _toNewest,
                                )
                              : Composer(
                                  session: _session,
                                  channelId: widget.channel.id,
                                  channel: widget.channel,
                                  controller: _text,
                                  focusNode: _writing,
                                  hint: _timeline.root?.isStream ?? false
                                      ? 'Message the stream chat'
                                      : _isThread
                                      ? 'Reply'
                                      : 'Message ${widget.channel.name}',
                                  files: _timeline.draftFiles,
                                  voiceDraft: _timeline.voiceDraft,
                                  wait: _timeline.wait,
                                  rollProblem: _timeline.rollProblem,
                                  maxFileBytes:
                                      widget.channel.may('attach_files')
                                      ? _session.server?.maxFileBytes
                                      : null,
                                  onMakePoll: _session.hasPolls
                                      ? () => unawaited(_makePoll())
                                      : null,
                                  onFindTime: _session.hasFreeTimes
                                      ? () => unawaited(_findTime())
                                      : null,
                                  onPlanGameNight:
                                      !_isThread && _session.canPlanGameNights
                                      ? () => unawaited(_planGameNight())
                                      : null,
                                  onAddTask: _session.hasTasks(widget.channel)
                                      ? () => unawaited(
                                          makeTaskIn(
                                            context,
                                            _session,
                                            widget.channel,
                                          ),
                                        )
                                      : null,
                                  onAddCounter:
                                      _session.hasCountersIn(widget.channel.id)
                                      ? () => unawaited(
                                          addCounterIn(
                                            context,
                                            _session,
                                            widget.channel,
                                          ),
                                        )
                                      : null,
                                  onSomethingBroke: _session.mayOpenIncidents
                                      ? () => unawaited(
                                          saySomethingBroke(context, _session),
                                        )
                                      : null,
                                  onSendGif: _sendGif,
                                  onSend: _send,
                                  // Otherwise it would take the keyboard from the command line.
                                  takesFocus:
                                      _isThread || !context.palette.hasLines,
                                  onTyped: (text) {
                                    if (_refusal != null) {
                                      setState(() => _refusal = null);
                                    }
                                    _session.typing.typed(
                                      _timeline,
                                      isEmpty: text.trim().isEmpty,
                                    );
                                  },
                                ),
                        ),
                      ],
                    ),
                  )
                : _session.incidentOf(channel)?.isOver ?? false
                ? OverLine(session: _session, channel: channel)
                : _session.server?.timedOutUntil != null
                ? TimeoutNote(until: _session.server!.timedOutUntil!)
                : _session.server?.lockdown?.isReadOnly ?? false
                ? LockdownNote(_session.server!.lockdown!)
                : Text(
                    'You can read this channel but not write in it. Ask someone '
                    'who manages the server.',
                    style: TextStyle(
                      fontSize: 15,
                      color: context.palette.muted,
                    ),
                  ),
          ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: inset),
          // The line with the form says it above the box.
          child: widget.writer == null && hasForms && !needsForm
              ? const SizedBox(height: 12)
              : TypingSign(session: _session, timeline: _timeline),
        ),
      ],
    );
  }
}

/// How long one picture and name stand for everything that someone writes.
const oneAuthorFor = Duration(minutes: 5);

/// The messages that go under the picture and name of the one before them, because the same
/// person wrote both.
Set<Object> _followers(
  List<Message> sent,
  List<PendingMessage> pending,
  Message? target, {
  required String ownId,
}) {
  final followers = <Object>{};
  // Who wrote the message with the last picture, and when. Null if the next message needs
  // its own.
  ({String? by, DateTime at})? head;
  void add(Object message, String? by, DateTime at) {
    if (head case final head?
        when head.by == by &&
            DateUtils.isSameDay(head.at, at) &&
            at.difference(head.at).abs() < oneAuthorFor) {
      followers.add(message);
    } else {
      head = (by: by, at: at);
    }
  }

  for (final message in sent) {
    // Every deleted account has the same id. A marked message stands alone, and so does one
    // that nobody wrote.
    final isAlone =
        message.kind != MessageKind.person ||
        message.authorId == deletedAccountId ||
        message.isSavedCopy ||
        message.id == target?.id;
    if (isAlone) head = null;
    add(message, message.authorId, message.createdAt);
    if (isAlone || message.replyCount > 0) head = null;
  }
  for (final message in pending) {
    add(message, ownId, message.createdAt);
  }
  return followers;
}

/// Tells that someone saved a copy of the channel.
class SavedCopyLine extends StatelessWidget {
  const SavedCopyLine(this.message, {super.key});

  final Message message;

  @override
  Widget build(BuildContext context) {
    final color = context.palette.muted;
    return MergeSemantics(
      child: Row(
        spacing: 10,
        children: [
          Icon(Icons.download_outlined, size: 20, color: color),
          Flexible(
            child: Text(
              '${message.authorName} saved a copy of this channel',
              style: TextStyle(fontSize: 15, color: color),
            ),
          ),
          Text(
            timeOf(context, message.createdAt),
            style: TextStyle(fontSize: 13, color: color),
          ),
        ],
      ),
    );
  }
}

/// Marks the message that someone asked to see.
class FoundMessage extends StatelessWidget {
  const FoundMessage({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(8),
    decoration: BoxDecoration(
      color: context.palette.panel,
      border: Border.all(color: context.palette.warning),
      borderRadius: context.palette.corners,
    ),
    child: child,
  );
}

class DayLine extends StatelessWidget {
  const DayLine(this.day, {super.key});

  final DateTime day;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final now = DateTime.now();
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    final name = DateUtils.isSameDay(day, now)
        ? 'Today'
        : DateUtils.isSameDay(day, yesterday)
        ? 'Yesterday'
        : MaterialLocalizations.of(context).formatFullDate(day);
    return Padding(
      padding: EdgeInsets.only(bottom: palette.gap),
      child: LayoutBuilder(
        builder: (_, box) => Row(
          spacing: 12,
          children: [
            Expanded(child: Divider(color: palette.line)),
            // A whole date with large text needs more than one line on a phone.
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: box.maxWidth - 64),
              child: Text(
                name,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: palette.muted),
              ),
            ),
            Expanded(child: Divider(color: palette.line)),
          ],
        ),
      ),
    );
  }
}

/// Stands above the chat of a stream, because its picture is encrypted and this is not.
class _AboutChat extends StatelessWidget {
  const _AboutChat();

  @override
  Widget build(BuildContext context) => Text(
    'Everyone who can see the channel can read this chat, and it stays when the '
    'stream ends. The picture is encrypted. The chat and the title are not, so '
    'the server can read them.',
    style: TextStyle(fontSize: 14, height: 1.4, color: context.palette.muted),
  );
}

/// The message that started a thread, above its replies.
class _ThreadTop extends StatelessWidget {
  const _ThreadTop({required this.count, required this.child});

  final int count;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      child,
      Divider(height: 32, color: context.palette.line),
      Text(
        count == 0 ? 'No replies yet' : repliesText(count),
        style: TextStyle(fontSize: 14, color: context.palette.muted),
      ),
    ],
  );
}

const _longest = 8000;

/// Sends what is written in [field] and the files beside it, and empties both. Answers false,
/// and changes nothing, if there is nothing to send, too much of it, or slow mode says to wait.
bool sendWritten(
  Session session,
  Timeline timeline,
  TextEditingController field,
) {
  final text = field.text.trim();
  final files = timeline.draftFiles.value;
  if (text.isEmpty && files.isEmpty ||
      files.length > filesPerMessage ||
      tooLong(text) > 0 ||
      timeline.wait.isOn) {
    return false;
  }
  if (rollIn(text) case final dice? when session.rollsInText) {
    unawaited(_rollWritten(session, timeline, field, dice));
    return true;
  }
  field.clear();
  session.typing.stopped(timeline);
  timeline.draftFiles.value = const [];
  final channel = session.channelOf(timeline.channelId);
  final body = writeMentions(text, mentionable(session, channel));
  unawaited(
    timeline.send(
      body,
      files: files,
      comesBack: true,
      asksAi: session.aiIn(channel) != null && asksAi(body),
    ),
  );
  return true;
}

/// Whom a message in [channel] can mention. Where people ask the AI, `@ai` means only that,
/// whatever someone calls themselves.
Iterable<Member> mentionable(Session session, Channel? channel) {
  if (session.aiIn(channel) == null) return session.members;
  bool isAi(String name) => name.trim().toLowerCase() == 'ai';
  return session.members.where(
    (person) => !isAi(person.username) && !isAi(person.displayName),
  );
}

/// Whether what is written in [field] can be sent. Before someone's first question to the
/// AI, it asks them.
Future<bool> mayAskAi(
  BuildContext context,
  Session session,
  Timeline timeline,
  TextEditingController field,
) async {
  final channel = session.channelOf(timeline.channelId);
  final body = writeMentions(field.text, mentionable(session, channel));
  return !asksAi(body) || await knowsWhereItGoes(context, session, channel);
}

/// What is written stays until the dice have fallen, so that a mistake can be put right.
Future<void> _rollWritten(
  Session session,
  Timeline timeline,
  TextEditingController field,
  String dice,
) async {
  if (timeline.draftFiles.value.isNotEmpty) {
    timeline.rollProblem.value = 'A roll has no files. Take them off first.';
    return;
  }
  final written = field.text;
  timeline.rollProblem.value = null;
  try {
    await timeline.roll(dice);
  } on ApiException catch (error) {
    timeline.rollProblem.value = error.message;
    return;
  }
  // The channel may be closed by now.
  if (timeline.draft != written) return;
  field.clear();
  session.typing.stopped(timeline);
}

/// How many characters [text] is over the server's limit.
int tooLong(String text) => text.runes.length - _longest;

/// Offers names in [child] where there are people to mention, and short commands in a message
/// box.
Widget _mentioning({
  required Session session,
  required String? channelId,
  required TextEditingController controller,
  bool isMessageBox = false,
  required Widget child,
}) => channelId == null && !isMessageBox
    ? child
    : MentionPicker(
        session: session,
        channelId: channelId,
        controller: controller,
        hasShortCommands: isMessageBox,
        child: child,
      );

/// The box to write in.
class Composer extends StatelessWidget {
  const Composer({
    super.key,
    required this.session,
    required this.channelId,
    required this.controller,
    required this.focusNode,
    required this.hint,
    required this.files,
    required this.voiceDraft,
    this.channel,
    required this.maxFileBytes,
    required this.onMakePoll,
    required this.onSendGif,
    required this.onFindTime,
    required this.onPlanGameNight,
    required this.onAddTask,
    required this.onAddCounter,
    required this.onSomethingBroke,
    required this.onSend,
    required this.onTyped,
    required this.takesFocus,
    this.wait,
    this.rollProblem,
  });

  final Session session;

  /// How long slow mode still lasts. Null where there is none.
  final SlowWait? wait;

  /// Why the last dice were not rolled. Null where there are none.
  final ValueNotifier<String?>? rollProblem;

  /// Whose people can be mentioned. Null where nobody is.
  final String? channelId;
  final MessageController controller;
  final FocusNode focusNode;
  final String hint;
  final ValueNotifier<List<OutgoingFile>> files;

  /// Where a voice message is recorded. A [VoiceBar] has to show it.
  final ValueNotifier<VoiceDraft?> voiceDraft;

  /// Null in a private conversation, where `@ai` means nothing.
  final Channel? channel;

  /// Null when no files can be shared here.
  final int? maxFileBytes;

  /// Null when no polls can be made here.
  final VoidCallback? onMakePoll;

  /// Sends a GIF at once and by itself, or adds it to [files] while slow mode says to wait.
  /// Null when none can be sent here.
  final ValueChanged<ServerGif>? onSendGif;

  /// The same for asking when people are free.
  final VoidCallback? onFindTime;

  /// The same for starting a vote on a game night.
  final VoidCallback? onPlanGameNight;

  /// Null when no tasks can be made here.
  final VoidCallback? onAddTask;

  /// Null when nothing can be counted here.
  final VoidCallback? onAddCounter;

  /// Null for people who can't open channels for that.
  final VoidCallback? onSomethingBroke;
  final VoidCallback onSend;

  /// What the person wrote so far. Not called for changes that they did not type.
  final ValueChanged<String> onTyped;

  /// Whether someone can write here as soon as it opens.
  final bool takesFocus;

  Future<void> _addEmoji(BuildContext context, EmojiList? own) async {
    final chosen = await chooseEmoji(
      context,
      title: 'Add an emoji',
      own: own,
      serverName: session.server?.name,
      onGifs: switch (onSendGif) {
        final send? when maxFileBytes != null => () => unawaited(
          _chooseGif(context, send),
        ),
        _ => null,
      },
    );
    if (chosen == null || !context.mounted) return;
    controller.write(chosen.emoji);
    focusNode.requestFocus();
  }

  /// What someone has written stays in the box.
  Future<void> _chooseGif(
    BuildContext context,
    ValueChanged<ServerGif> send,
  ) async {
    final gif = await chooseGif(
      context,
      session,
      fromAnyServer: channelId == null,
    );
    if (gif == null) return;
    send(gif);
    if (context.mounted) focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) => LongPastes(
    files: files,
    text: controller,
    maxFileBytes: maxFileBytes,
    fits: (text) => tooLong(text) <= 0,
    builder: _box,
  );

  Widget _box(BuildContext context, PasteChoices pastes) {
    final palette = context.palette;
    final hasKeyboard = defaultTargetPlatform != TargetPlatform.android;
    return ListenableBuilder(
      listenable: Listenable.merge([controller, files, wait, rollProblem]),
      builder: (context, _) {
        final channel = channelId;
        final own = channel == null ? null : session.emojiIn(channel);
        final over = tooLong(controller.text);
        final tooMany = files.value.length > filesPerMessage;
        final isEmpty = controller.text.trim().isEmpty && files.value.isEmpty;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            if (rollProblem?.value case final problem?) Problem(problem),
            if (channelId == null &&
                session.triesLater &&
                rollIn(controller.text) != null)
              Text(
                'Dice only work in channels.',
                style: TextStyle(fontSize: 14, color: palette.muted),
              ),
            if (over > 0)
              Problem(
                '$over characters too long to send.'
                '${maxFileBytes == null ? " You can't attach files here, and a "
                          'message holds ${countText(_longest)} characters.' : ''}',
              ),
            ?pastes.note(),
            if (tooMany)
              const Problem('A message can hold $filesPerMessage files.'),
            if (this.channel case final channel?
                when session.triesLater &&
                    (session.server?.ai?.isOn ?? false) &&
                    session.aiIn(channel) == null &&
                    asksAi(controller.text))
              Text(
                "The AI isn't allowed here, so nobody will answer.",
                style: TextStyle(fontSize: 14, color: palette.muted),
              ),
            if (files.value.isNotEmpty)
              AttachedFiles(
                files: files,
                maxFileBytes: maxFileBytes,
                asText: pastes.asText,
                canHide:
                    channelId != null && (session.server?.hasSpoilers ?? false),
                wordsFor: switch (channelId) {
                  final id? =>
                    session.server?.channels
                            .where((channel) => channel.id == id)
                            .firstOrNull
                            ?.name ??
                        'this channel',
                  null => null,
                },
              ),
            CallbackShortcuts(
              bindings: {
                // Shift and Enter still starts a new line.
                if (hasKeyboard && !controller.value.isComposingRangeValid)
                  const SingleActivator(LogicalKeyboardKey.enter): onSend,
              },
              child: _mentioning(
                session: session,
                channelId: channelId,
                controller: controller,
                isMessageBox: true,
                child: RestingCursor(
                  controller: controller,
                  focusNode: focusNode,
                  child: TextField(
                    controller: controller,
                    style: ReadingScope.messageStyle(context),
                    focusNode: focusNode,
                    onChanged: (text) {
                      rollProblem?.value = null;
                      onTyped(text);
                    },
                    autofocus: takesFocus && hasKeyboard,
                    minLines: 1,
                    maxLines: 8,
                    textCapitalization: TextCapitalization.sentences,
                    keyboardType: TextInputType.multiline,
                    inputFormatters: [
                      ...controller.formatters,
                      ...pastes.formatters,
                    ],
                    decoration: InputDecoration(
                      hintText: hint,
                      // Beside the buttons, large words would take the room of the messages.
                      hintMaxLines: hasLargeText(context) ? 1 : null,
                      contentPadding: EdgeInsets.all(palette.composerPadding),
                      prefixIcon:
                          maxFileBytes == null &&
                              onMakePoll == null &&
                              onFindTime == null &&
                              onPlanGameNight == null &&
                              onAddTask == null &&
                              onAddCounter == null &&
                              onSomethingBroke == null &&
                              !session.triesLater
                          ? null
                          : AttachButton(
                              files: files,
                              maxFileBytes: maxFileBytes,
                              onMakePoll: onMakePoll,
                              onFindTime: onFindTime,
                              onPlanGameNight: onPlanGameNight,
                              onAddTask: onAddTask,
                              onAddCounter: onAddCounter,
                              onSomethingBroke: onSomethingBroke,
                              takesScreenshots: channelId != null,
                              onAddTime: session.triesLater
                                  ? () => unawaited(
                                      addMoment(context, controller, focusNode),
                                    )
                                  : null,
                              onHide: session.triesLater
                                  ? () {
                                      controller.hide();
                                      focusNode.requestFocus();
                                    }
                                  : null,
                            ),
                      suffixIcon: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // The emoji of a server mean nothing in private messages.
                          if (channelId == null || own != null)
                            IconButton(
                              tooltip: 'Add an emoji',
                              color: palette.text,
                              icon: const Icon(Icons.emoji_emotions_outlined),
                              onPressed: () => _addEmoji(context, own),
                            ),
                          if (maxFileBytes case final max?)
                            RecordVoiceButton(
                              draft: voiceDraft,
                              maxFileBytes: max,
                            ),
                          if (wait case final wait? when wait.isOn)
                            SlowSend(wait: wait)
                          else
                            IconButton(
                              tooltip: 'Send',
                              color: palette.text,
                              icon: const Icon(Icons.send_outlined),
                              onPressed: over > 0 || tooMany || isEmpty
                                  ? null
                                  : onSend,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Changes a message that was sent.
class EditDialog extends StatefulWidget {
  const EditDialog({
    super.key,
    required this.session,
    required this.channelId,
    required this.text,
    required this.mayBeEmpty,
    required this.onSave,
  });

  final Session session;

  /// Whose people can be mentioned. Null where nobody is.
  final String? channelId;
  final String text;

  /// A message with files needs no text.
  final bool mayBeEmpty;

  /// Throws an [ApiException] when it could not be saved.
  final Future<void> Function(String text) onSave;

  @override
  State<EditDialog> createState() => _EditDialogState();
}

class _EditDialogState extends State<EditDialog> {
  late final _text = MessageController(
    text: widget.text,
    triesLater: () => widget.session.triesLater,
  );
  bool _isSaving = false;
  String? _problem;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _isSaving = true;
      _problem = null;
    });
    try {
      await widget.onSave(_text.text.trim());
      if (mounted) Navigator.pop(context);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _problem = error.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Edit message'),
    content: SizedBox(
      width: 520,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Flexible(
            child: _mentioning(
              session: widget.session,
              channelId: widget.channelId,
              controller: _text,
              child: TextField(
                controller: _text,
                inputFormatters: _text.formatters,
                style: ReadingScope.messageStyle(context),
                autofocus: true,
                minLines: 2,
                maxLines: 12,
              ),
            ),
          ),
          if (_problem case final problem?) Problem(problem),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      ListenableBuilder(
        listenable: _text,
        builder: (context, _) {
          final text = _text.text.trim();
          return FilledButton(
            onPressed:
                _isSaving ||
                    text.isEmpty && !widget.mayBeEmpty ||
                    tooLong(text) > 0
                ? null
                : _save,
            child: const Text('Save'),
          );
        },
      ),
    ],
  );
}
