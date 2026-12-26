import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../files/attach_files.dart';
import '../files/outgoing_file.dart';
import '../state/session.dart';
import '../state/timeline.dart';
import '../theme/palette.dart';
import 'mentions.dart';
import 'message_tile.dart';
import 'parts.dart';

/// The messages of a channel or a thread, and the box to write in.
class TimelineView extends StatefulWidget {
  const TimelineView({
    super.key,
    required this.session,
    required this.timeline,
    required this.channel,
    this.whenEmpty,
  });

  final Session session;
  final Timeline timeline;
  final Channel channel;

  /// Shown instead of messages while there are none.
  final Widget? whenEmpty;

  @override
  State<TimelineView> createState() => _TimelineViewState();
}

class _TimelineViewState extends State<TimelineView>
    with WidgetsBindingObserver {
  final _scroll = ScrollController();
  late final _text = TextEditingController(text: widget.timeline.draft);
  final _writing = FocusNode();

  /// The newest message shown while someone reads further up. Newer ones wait,
  /// so that nothing moves under their eyes.
  int? _heldAt;

  Session get _session => widget.session;
  Timeline get _timeline => widget.timeline;
  bool get _isThread => _timeline.root != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scroll.addListener(_onScroll);
    _text.addListener(() => _timeline.draft = _text.text);
    _timeline.addListener(_onChange);
    _onChange();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timeline.removeListener(_onChange);
    _scroll.dispose();
    _text.dispose();
    _writing.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _markRead();

  void _onChange() {
    if (mounted) setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _markRead();
      // A short page may leave no room to scroll for more.
      if (_scroll.hasClients) _onScroll();
    });
  }

  void _markRead() {
    final state = WidgetsBinding.instance.lifecycleState;
    final isLooking = state == null || state == AppLifecycleState.resumed;
    if (mounted && isLooking && _heldAt == null) _session.markRead();
  }

  void _onScroll() {
    final position = _scroll.position;
    if (position.extentAfter < 600) unawaited(_timeline.loadOlder());
    final isReadingBack = position.pixels > 80;
    if (isReadingBack == (_heldAt != null)) return;
    setState(() {
      _heldAt = isReadingBack ? _timeline.messages.lastOrNull?.seq : null;
    });
    _markRead();
  }

  void _toNewest() {
    setState(() => _heldAt = null);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _markRead();
  }

  void _send() {
    final text = _text.text.trim();
    final files = _timeline.draftFiles.value;
    if (text.isEmpty && files.isEmpty ||
        files.length > filesPerMessage ||
        _tooLong(text) > 0) {
      return;
    }
    _text.clear();
    _timeline.draftFiles.value = const [];
    unawaited(_timeline.send(writeMentions(text, _session.idOf), files: files));
    _toNewest();
    _writing.requestFocus();
  }

  void _takeBack(PendingMessage message) {
    _timeline.discard(message);
    final text = readMentions(message.body, _session.usernameOf);
    _text.text = [
      if (text.isNotEmpty) text,
      if (_text.text.isNotEmpty) _text.text,
    ].join('\n');
    final files = _timeline.draftFiles;
    files.value = [...message.files, ...files.value];
    _writing.requestFocus();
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
    await showDialog<void>(
      context: context,
      builder: (_) => _EditDialog(
        text: readMentions(message.body, _session.usernameOf),
        mayBeEmpty: message.files.isNotEmpty,
        onSave: (text) async {
          final body = writeMentions(text, _session.idOf);
          if (body == message.body) return;
          _timeline.apply(await _session.api.edit(message.id, body));
        },
      ),
    );
  }

  Future<void> _delete(Message message) async {
    final isSure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this message?'),
        content: const Text('It is erased for everyone at once.'),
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
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (isSure != true || !mounted) return;
    // The live update takes it off the screen.
    await _attempt(() => _session.api.delete(message.id));
  }

  Widget _tile(Message message, {bool isInThread = false}) {
    final isMine = message.authorId == _session.account.id;
    return MessageTile(
      key: ValueKey(message.id),
      session: _session,
      message: message,
      isInThread: isInThread,
      onEdit: isMine ? () => _edit(message) : null,
      onDelete: isMine || widget.channel.may('manage_messages')
          ? () => _delete(message)
          : null,
    );
  }

  Widget _messages() {
    final palette = context.palette;
    final held = _heldAt;
    final shown = [
      for (final message in _timeline.messages)
        if (held == null || message.seq <= held) message,
    ];
    final pending = held == null ? _timeline.pending : const <PendingMessage>[];
    final root = _timeline.root;
    final hasTop = root != null || _timeline.hasOlder;
    final count = pending.length + shown.length;
    return ListView.builder(
      controller: _scroll,
      reverse: true,
      padding: EdgeInsets.symmetric(
        horizontal: _isThread ? 20 : 28,
        vertical: 16,
      ),
      itemCount: count + (hasTop ? 1 : 0),
      itemBuilder: (context, index) {
        final gap = EdgeInsets.only(top: palette.gap);
        if (index == count) {
          if (_timeline.olderProblem case final problem?) {
            return Note(
              text: problem.message,
              action: OutlinedButton(
                onPressed: _timeline.retryOlder,
                child: const Text('Try again'),
              ),
            );
          }
          if (_timeline.hasOlder) {
            return const Center(child: Text('Loading older messages…'));
          }
          return _ThreadTop(
            count: _timeline.messages.length,
            child: _tile(root!, isInThread: true),
          );
        }
        if (index < pending.length) {
          final message = pending[pending.length - 1 - index];
          return Padding(
            key: ValueKey(message.nonce),
            padding: gap,
            child: PendingTile(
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
                !DateUtils.isSameDay(
                  shown[at - 1].createdAt,
                  message.createdAt,
                ));
        return Padding(
          key: ValueKey(message.id),
          padding: gap,
          child: Column(
            children: [
              if (startsDay) _Day(message.createdAt),
              _tile(message, isInThread: _isThread),
            ],
          ),
        );
      },
    );
  }

  Widget _body() {
    if (!_timeline.isLoaded) {
      final problem = _timeline.problem;
      return Center(
        child: problem == null
            ? const Text('Loading messages…')
            : Padding(
                padding: const EdgeInsets.all(28),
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
    final isEmpty = _timeline.messages.isEmpty && _timeline.pending.isEmpty;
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
    return SelectionArea(child: _messages());
  }

  @override
  Widget build(BuildContext context) {
    final held = _heldAt;
    final hasNewer =
        held != null && (_timeline.messages.lastOrNull?.seq ?? 0) > held;
    final inset = _isThread ? 20.0 : 28.0;
    return Column(
      children: [
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(child: _body()),
              if (held != null)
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
        Padding(
          padding: EdgeInsets.fromLTRB(inset, 0, inset, 16),
          child: widget.channel.may('send_messages')
              ? _Composer(
                  controller: _text,
                  focusNode: _writing,
                  hint: _isThread ? 'Reply' : 'Message ${widget.channel.name}',
                  files: _timeline.draftFiles,
                  maxFileBytes: widget.channel.may('attach_files')
                      ? _session.server?.maxFileBytes
                      : null,
                  onSend: _send,
                )
              : Text(
                  'You can read this channel but not write in it. Ask someone '
                  'who manages the server.',
                  style: TextStyle(fontSize: 15, color: context.palette.muted),
                ),
        ),
      ],
    );
  }
}

class _Day extends StatelessWidget {
  const _Day(this.day);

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
      child: Row(
        spacing: 12,
        children: [
          Expanded(child: Divider(color: palette.line)),
          Text(name, style: TextStyle(fontSize: 13, color: palette.muted)),
          Expanded(child: Divider(color: palette.line)),
        ],
      ),
    );
  }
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

/// How many characters [text] is over the server's limit.
int _tooLong(String text) => text.runes.length - _longest;

class _Composer extends StatelessWidget {
  const _Composer({
    required this.controller,
    required this.focusNode,
    required this.hint,
    required this.files,
    required this.maxFileBytes,
    required this.onSend,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String hint;
  final ValueNotifier<List<OutgoingFile>> files;

  /// Null when no files can be shared here.
  final int? maxFileBytes;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final hasKeyboard = defaultTargetPlatform != TargetPlatform.android;
    return ListenableBuilder(
      listenable: Listenable.merge([controller, files]),
      builder: (context, _) {
        final over = _tooLong(controller.text);
        final tooMany = files.value.length > filesPerMessage;
        final isEmpty = controller.text.trim().isEmpty && files.value.isEmpty;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            if (over > 0) Problem('$over characters too long to send.'),
            if (tooMany)
              const Problem('A message can hold $filesPerMessage files.'),
            if (files.value.isNotEmpty) AttachedFiles(files: files),
            CallbackShortcuts(
              bindings: {
                // Shift and Enter still starts a new line.
                if (hasKeyboard && !controller.value.isComposingRangeValid)
                  const SingleActivator(LogicalKeyboardKey.enter): onSend,
              },
              child: TextField(
                controller: controller,
                focusNode: focusNode,
                autofocus: hasKeyboard,
                minLines: 1,
                maxLines: 8,
                textCapitalization: TextCapitalization.sentences,
                keyboardType: TextInputType.multiline,
                decoration: InputDecoration(
                  hintText: hint,
                  contentPadding: const EdgeInsets.all(16),
                  prefixIcon: switch (maxFileBytes) {
                    final max? => AttachButton(files: files, maxFileBytes: max),
                    null => null,
                  },
                  suffixIcon: IconButton(
                    tooltip: 'Send',
                    color: palette.text,
                    icon: const Icon(Icons.send_outlined),
                    onPressed: over > 0 || tooMany || isEmpty ? null : onSend,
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

class _EditDialog extends StatefulWidget {
  const _EditDialog({
    required this.text,
    required this.mayBeEmpty,
    required this.onSave,
  });

  final String text;

  /// A message with files needs no text.
  final bool mayBeEmpty;

  /// Throws an [ApiException] when it could not be saved.
  final Future<void> Function(String text) onSave;

  @override
  State<_EditDialog> createState() => _EditDialogState();
}

class _EditDialogState extends State<_EditDialog> {
  late final _text = TextEditingController(text: widget.text);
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
            child: TextField(
              controller: _text,
              autofocus: true,
              minLines: 2,
              maxLines: 12,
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
                    _tooLong(text) > 0
                ? null
                : _save,
            child: const Text('Save'),
          );
        },
      ),
    ],
  );
}
