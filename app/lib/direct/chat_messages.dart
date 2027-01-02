import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../message_body/message_copying.dart';
import '../screens/timeline_view.dart';
import '../seasons/season_art.dart';
import '../state/session.dart';
import '../stream_windows/stream_windows.dart';
import '../theme/palette.dart';
import '../times/read_moments.dart';
import 'chat_entries.dart';
import 'chat_view.dart';
import 'direct_messages.dart';
import 'direct_parts.dart';
import 'direct_words.dart';

/// What was written and what happened in a conversation, the newest at the bottom.
class ChatMessages extends StatefulWidget {
  const ChatMessages({
    super.key,
    required this.session,
    required this.chat,
    this.target,
    required this.mayWrite,
    required this.onReply,
    required this.onDetails,
  });

  final Session session;
  final DirectChat chat;

  /// The id of a message to start at, in place of the newest one.
  final String? target;
  final bool mayWrite;
  final void Function(DirectMessage message) onReply;
  final VoidCallback onDetails;

  @override
  State<ChatMessages> createState() => ChatMessagesState();
}

class ChatMessagesState extends State<ChatMessages>
    with WidgetsBindingObserver {
  final _scroll = ScrollController();

  /// The newest entry shown while someone reads further up. Newer ones wait, so that
  /// nothing moves under their eyes.
  int? _heldAt;

  /// The message in the middle, if this shows what is around one. What came after it is on
  /// the other side of the middle, so that nothing moves.
  String? _target;
  static const _olderKey = ValueKey('older');

  /// Whether the person wants to see the messages of a request.
  bool _isUncovered = false;

  /// Messages of blocked people that the person wants to see.
  final _shownAnyway = <String>{};

  DirectChat get _chat => widget.chat;
  Session get _session => widget.session;
  bool get _isCovered => _chat.state == DirectState.request && !_isUncovered;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scroll.addListener(_onScroll);
    _chat.addListener(_afterChange);
    if (widget.target case final target?) {
      scheduleMicrotask(() => unawaited(goTo(target)));
    }
    _afterChange();
  }

  @override
  void didUpdateWidget(ChatMessages oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.target != oldWidget.target && widget.target != null) {
      unawaited(goTo(widget.target!));
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A window with a stream may have got the keyboard, or lost it.
    StreamWindows.maybeOf(context);
    _afterChange();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _markRead();

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _chat.removeListener(_afterChange);
    _session.chatsInView.remove(_chat);
    _scroll.dispose();
    super.dispose();
  }

  void _afterChange() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted) return;
    _markRead();
    // A short page may leave no room to scroll for more.
    if (_scroll.hasClients) _onScroll();
  });

  /// Whether the end is on screen.
  bool get _isLow =>
      !_scroll.hasClients ||
      _scroll.position.pixels - _scroll.position.minScrollExtent <= 80;

  /// Whether the person is looking at the newest message.
  bool get _isAtNewest {
    final state = WidgetsBinding.instance.lifecycleState;
    return (state == null || state == AppLifecycleState.resumed) &&
        !(StreamWindows.maybeOf(context)?.hasFocus ?? false) &&
        _heldAt == null &&
        _isLow &&
        _chat.isLoaded &&
        !_isCovered;
  }

  void _markRead() {
    if (!mounted) return;
    if (_isAtNewest) {
      _session.chatsInView.add(_chat);
      _chat.markRead();
    } else {
      _session.chatsInView.remove(_chat);
    }
  }

  void _onScroll() {
    final position = _scroll.position;
    if (position.extentAfter < 600 && _chat.hasOlder) {
      unawaited(_chat.loadOlder());
    }
    if (_target != null) {
      setState(() {});
      return _markRead();
    }
    final isReadingBack = position.pixels > 80;
    if (isReadingBack == (_heldAt != null)) return;
    setState(() {
      _heldAt = isReadingBack ? _chat.entries.lastOrNull?.number : null;
    });
    _markRead();
  }

  void toNewest() {
    setState(() => _heldAt = _target = null);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _markRead();
  }

  /// Shows the message with [id], or says that it is not here.
  Future<void> goTo(String id) async {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    await _chat.loadTo(id);
    if (!mounted) return;
    if (_find(id) == null) {
      messenger?.showSnackBar(
        const SnackBar(content: Text('That message is not on this device.')),
      );
      return;
    }
    setState(() {
      _heldAt = null;
      _target = id;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      // Leaves room to see a little of what came after.
      final low = _scroll.position.minScrollExtent;
      _scroll.jumpTo(low < -200 ? -200 : low);
      _markRead();
    });
  }

  DirectMessage? _find(String id) => _chat.entries
      .whereType<DirectMessage>()
      .where((one) => one.id == id)
      .firstOrNull;

  bool _isHidden(DirectEntry entry) =>
      entry is DirectMessage &&
      _session.hasBlocked(entry.authorId) &&
      _chat.isGroup &&
      !_shownAnyway.contains(entry.id);

  /// The messages that go under the picture and name of the one before them.
  Set<Object> _followers(List<Object> shown) {
    final followers = <Object>{};
    ({String by, DateTime at})? head;
    for (final item in shown) {
      final (by, at) = switch (item) {
        DirectMessage(:final authorId, :final at)
            when !_isHidden(item) &&
                item.id != _target &&
                item.replyTo == null =>
          (authorId, at),
        DirectOutgoing(:final createdAt, replyTo: null) => (
          _session.account.id,
          createdAt,
        ),
        _ => (null, null),
      };
      if (by == null || at == null) {
        head = null;
      } else if (head != null &&
          head.by == by &&
          DateUtils.isSameDay(head.at, at) &&
          at.difference(head.at).abs() < oneAuthorFor) {
        followers.add(item);
      } else {
        head = (by: by, at: at);
      }
    }
    return followers;
  }

  Widget _item(List<Object> shown, int at, Set<Object> followers) {
    final palette = context.palette;
    final item = shown[at];
    final when = switch (item) {
      DirectEntry(:final at) => at,
      DirectOutgoing(:final createdAt) => createdAt,
      _ => DateTime.now(),
    };
    final before = at == 0
        ? null
        : switch (shown[at - 1]) {
            DirectEntry(:final at) => at,
            DirectOutgoing(:final createdAt) => createdAt,
            _ => null,
          };
    final startsDay = before == null || !DateUtils.isSameDay(before, when);
    final follows = followers.contains(item) && !startsDay;
    final Widget child = switch (item) {
      final DirectNews news => ChatNews(
        session: _session,
        chat: _chat,
        news: news,
        onDetails: widget.onDetails,
      ),
      final DirectMessage message when _isHidden(message) => ChatLine(
        icon: Icons.block,
        text: 'A message from someone you blocked',
        button: 'Show',
        onPressed: () => setState(() => _shownAnyway.add(message.id)),
      ),
      final DirectMessage message => ChatMessage(
        session: _session,
        chat: _chat,
        message: message,
        follows: follows,
        answered: message.replyTo == null ? null : _quoteOf(message.replyTo!),
        mayWrite: widget.mayWrite,
        isRequest: _chat.state == DirectState.request,
        onReply: () => widget.onReply(message),
      ),
      final DirectOutgoing message => ChatOutgoing(
        session: _session,
        chat: _chat,
        message: message,
        follows: follows,
        answered: message.replyTo == null ? null : _quoteOf(message.replyTo!),
      ),
      _ => const SizedBox.shrink(),
    };
    return Padding(
      key: _keyOf(item),
      padding: EdgeInsets.only(top: follows ? palette.smallGap : palette.gap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (startsDay) DayLine(when),
          if (item is DirectMessage && item.id == _target)
            FoundMessage(child: child)
          else
            child,
        ],
      ),
    );
  }

  static Key _keyOf(Object item) => ValueKey(switch (item) {
    DirectMessage(:final id) || DirectOutgoing(:final id) => id,
    // News can share its number with a message, and with other news.
    DirectNews(:final number, :final kind) => (number, kind),
    _ => item,
  });

  Quote _quoteOf(String id) {
    final message = _find(id);
    if (message == null) return const Quote('A message that is not here');
    if (_isHidden(message)) {
      return const Quote('A message from someone you blocked');
    }
    final by = message.authorId == _session.account.id
        ? 'You'
        : _session.nameInChat(_chat, message.authorId);
    final body = message.body.isEmpty
        ? 'a file'
        : readMoments(message.body, isLocal: _session.triesLater);
    return Quote(
      '$by: ${body.replaceAll(RegExp(r'\s+'), ' ')}',
      onPressed: () => unawaited(goTo(id)),
    );
  }

  Widget _covered() {
    final messages = _chat.entries.whereType<DirectMessage>().toList();
    if (messages.isEmpty) return const SizedBox.shrink();
    final from = _session.nameInChat(_chat, messages.last.authorId);
    final isOne = messages.length == 1;
    final when = TimeOfDay.fromDateTime(messages.last.at).format(context);
    return Align(
      alignment: Alignment.bottomLeft,
      child: Padding(
        padding: EdgeInsets.all(context.palette.inset),
        child: ChatLine(
          icon: Icons.lock_outline,
          text: _chat.isGroup
              ? '${messagesText(messages.length)}, $when'
              : '${messagesText(messages.length)} from $from, $when',
          button: isOne ? 'Show it' : 'Show them',
          onPressed: () {
            setState(() => _isUncovered = true);
            _afterChange();
          },
        ),
      ),
    );
  }

  Widget _list() {
    final palette = context.palette;
    final held = _heldAt;
    final shown = <Object>[
      for (final entry in _chat.entries)
        if (held == null || entry.number <= held) entry,
      if (held == null) ..._chat.outgoing,
    ];
    final followers = _followers(shown);
    final target = _target;
    final middle = target == null
        ? -1
        : shown.indexWhere((one) => one is DirectMessage && one.id == target);
    // How many go below the middle.
    final newer = middle < 0 ? 0 : shown.length - 1 - middle;
    final older = shown.length - newer;
    final inset = palette.inset;
    final places = {for (final (at, item) in shown.indexed) _keyOf(item): at};
    return CustomScrollView(
      controller: _scroll,
      reverse: true,
      center: _olderKey,
      slivers: [
        if (newer > 0)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(inset, 0, inset, 16),
            sliver: SliverList.builder(
              itemCount: newer,
              findChildIndexCallback: (key) => switch (places[key]) {
                final at? when at >= older => at - older,
                _ => null,
              },
              itemBuilder: (context, index) =>
                  _item(shown, older + index, followers),
            ),
          ),
        SliverPadding(
          key: _olderKey,
          padding: EdgeInsets.fromLTRB(inset, 16, inset, newer > 0 ? 0 : 16),
          sliver: SliverList.builder(
            itemCount: older + 1,
            findChildIndexCallback: (key) => switch (places[key]) {
              final at? when at < older => older - 1 - at,
              _ => null,
            },
            itemBuilder: (context, index) => index < older
                ? _item(shown, older - 1 - index, followers)
                : _chat.hasOlder
                ? const Center(child: Text('Loading older messages…'))
                : Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: WhoCanRead(_chat),
                  ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_chat.isLoaded) return const Center(child: Text('Loading messages…'));
    if (_isCovered) return _covered();
    final held = _heldAt;
    final hasNewer =
        held != null && (_chat.entries.lastOrNull?.number ?? 0) > held;
    final isAway = held != null || (_target != null && !_isLow);
    return Stack(
      children: [
        Positioned.fill(
          child: SeasonBehind(
            child: SelectionArea(child: CopiedMessages(child: _list())),
          ),
        ),
        if (isAway)
          Positioned(
            left: 8,
            right: 8,
            bottom: 8,
            child: Center(
              child: FilledButton.icon(
                onPressed: toNewest,
                icon: const Icon(Icons.arrow_downward),
                label: Text(hasNewer ? 'New messages' : 'To the newest'),
              ),
            ),
          ),
      ],
    );
  }
}
