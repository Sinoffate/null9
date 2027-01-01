import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../profiles/person_picture.dart';
import '../screens/menu_parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'decision_window.dart';
import 'decision_words.dart';
import 'decisions_scope.dart';

/// A decision to go to in the list. Another one with the same [id] goes there again.
class DecisionSpot {
  DecisionSpot(this.id);

  final String id;
}

/// What was decided in a channel, the newest first. Whoever shows it also has to have
/// [Session.decisions] load the list.
class DecisionsView extends StatefulWidget {
  const DecisionsView({
    super.key,
    required this.session,
    required this.channel,
    required this.onOpen,
    this.spot,
  });

  final Session session;
  final Channel channel;

  /// Leads to a message.
  final void Function(Message message) onOpen;
  final DecisionSpot? spot;

  @override
  State<DecisionsView> createState() => _DecisionsViewState();
}

class _DecisionsViewState extends State<DecisionsView> {
  /// The one that was opened last.
  late String? _open = widget.spot?.id;

  /// The one to scroll to, once it is loaded.
  late String? _sought = _open;
  final Map<String, GlobalKey> _keys = {};
  final Map<String, FocusNode> _focus = {};

  Session get _session => widget.session;
  DecisionPage? get _page => _session.decisions.lists[widget.channel.id];

  @override
  void initState() {
    super.initState();
    _session.decisions.addListener(_onChange);
    _seek();
  }

  @override
  void didUpdateWidget(DecisionsView old) {
    super.didUpdateWidget(old);
    if (widget.spot case final spot? when spot != old.spot) _goTo(spot.id);
  }

  @override
  void dispose() {
    _session.decisions.removeListener(_onChange);
    for (final node in _focus.values) {
      node.dispose();
    }
    super.dispose();
  }

  void _onChange() {
    setState(() {});
    _seek();
  }

  void _goTo(String id) {
    _open = _sought = id;
    _seek();
  }

  void _seek() {
    final id = _sought, page = _page;
    if (id == null || page == null) return;
    if (!page.decisions.any((one) => one.id == id)) {
      return _session.decisions.more(widget.channel.id);
    }
    _sought = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final at = _keys[id]?.currentContext;
      if (at != null && at.mounted) {
        unawaited(Scrollable.ensureVisible(at, alignment: 0.3));
      }
    });
  }

  void _choose(Decision decision) {
    setState(() {
      _open = decision.id;
      _sought = null;
    });
    if (decision.message case final message?) widget.onOpen(message);
  }

  /// Moves the focus to the decision [step] places further down.
  void _move(List<Decision> all, int from, int step) {
    final to = from + step;
    if (to < 0 || to >= all.length) return;
    _focus[all[to].id]?.requestFocus();
  }

  Future<void> _takeOff(Decision decision) async {
    final messenger = ScaffoldMessenger.of(context);
    final title = titleOf(_session, decision);
    final older = decision.mark.replacedBy == null
        ? _page?.decisions
              .where((one) => one.id == decision.replaces)
              .firstOrNull
        : null;
    final olderTitle = older == null ? null : titleOf(_session, older);
    final isSure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Take the mark off?'),
        content: Text(
          [
            title == null ? 'It leaves the list.' : '"$title" leaves the list.',
            if (decision.message != null) 'The message stays.',
            if (olderTitle != null)
              '"$olderTitle" is then no longer crossed out.',
          ].join(' '),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: context.palette.leave,
              foregroundColor: context.palette.onLeave,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Take it off'),
          ),
        ],
      ),
    );
    if (isSure != true) return;
    try {
      await _session.removeDecision(widget.channel.id, decision.id);
    } on ApiException catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(error.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final channel = widget.channel;
    final lists = _session.decisions.lists;
    final page = _page;
    if (page == null) {
      return lists.problemOf(channel.id) == null
          ? const Center(child: Text('Loading decisions…'))
          : _Empty(
              icon: Icons.warning_amber_rounded,
              title: 'The decisions could not be loaded',
              text: 'Check your connection.',
              action: OutlinedButton(
                onPressed: () => lists.retry(channel.id),
                child: const Text('Try again'),
              ),
            );
    }
    final all = page.decisions;
    final mayMark = mayDecide(channel);
    if (all.isEmpty) {
      return _Empty(
        icon: decisionIcon,
        title: 'Nothing is marked',
        text: mayMark ? 'Use "Keep" in the menu of a message.' : null,
      );
    }
    final ownId = _session.account.id;
    final ids = {for (final one in all) one.id};
    _keys.removeWhere((id, _) => !ids.contains(id));
    _focus.removeWhere((id, node) {
      final isGone = !ids.contains(id);
      if (isGone) node.dispose();
      return isGone;
    });
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        palette.threadInset,
        10,
        palette.threadInset,
        16,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          if (!mayMark)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                spacing: 10,
                children: [
                  Icon(Icons.lock_outline, size: 18, color: palette.muted),
                  Expanded(
                    child: Text(
                      'Only people who may write here can mark decisions.',
                      style: TextStyle(fontSize: 15, color: palette.muted),
                    ),
                  ),
                ],
              ),
            ),
          for (final (at, one) in all.indexed)
            CallbackShortcuts(
              key: _keys.putIfAbsent(one.id, GlobalKey.new),
              bindings: {
                const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                    _move(all, at, 1),
                const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                    _move(all, at, -1),
              },
              child: _Row(
                session: _session,
                decision: one,
                newer: all
                    .where((other) => other.id == one.mark.replacedBy)
                    .firstOrNull,
                place: page.hasMore ? null : '${at + 1} of ${all.length}',
                focus: _focus.putIfAbsent(one.id, FocusNode.new),
                isOpen: one.id == _open,
                onPressed: () => _choose(one),
                onNewer: (id) => setState(() => _goTo(id)),
                onChange:
                    mayMark && one.mark.markedBy == ownId && one.message != null
                    ? () => unawaited(
                        askWhatWasDecided(
                          context,
                          _session,
                          channel,
                          one.message!,
                          old: one,
                        ),
                      )
                    : null,
                onTakeOff:
                    one.mark.markedBy == ownId || channel.may('manage_messages')
                    ? () => unawaited(_takeOff(one))
                    : null,
              ),
            ),
          if (page.hasMore)
            Align(
              child: TextButton(
                onPressed: () => _session.decisions.more(channel.id),
                child: const Text('Show older ones'),
              ),
            ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.session,
    required this.decision,
    required this.newer,
    required this.place,
    required this.focus,
    required this.isOpen,
    required this.onPressed,
    required this.onNewer,
    required this.onChange,
    required this.onTakeOff,
  });

  final Session session;
  final Decision decision;

  /// The one that holds in place of it.
  final Decision? newer;

  /// Such as "1 of 4".
  final String? place;
  final FocusNode focus;
  final bool isOpen;
  final VoidCallback onPressed;
  final void Function(String id) onNewer;

  /// These are null when this person may not.
  final VoidCallback? onChange;
  final VoidCallback? onTakeOff;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final mark = decision.mark;
    final message = decision.message;
    final title = titleOf(session, decision);
    final isReplaced = mark.replacedBy != null;
    final isMine = mark.markedBy == session.account.id;
    final day = dayMarked(decision);
    final muted = TextStyle(fontSize: 15, color: palette.muted);
    final from = message == null || mark.line.isEmpty
        ? null
        : '${message.authorId == session.account.id ? 'You' : message.authorName}'
              ': ${wordsOf(session, message)}';
    final menu = menuGroups([
      [
        if (message != null)
          MenuRow(
            icon: Icons.chat_bubble_outline,
            text: 'Show in chat',
            onPressed: onPressed,
          ),
        if (onChange case final change?)
          MenuRow(
            icon: Icons.edit_outlined,
            text: 'Change it',
            onPressed: change,
          ),
      ],
      [
        if (onTakeOff case final takeOff?)
          MenuRow(
            icon: Icons.delete_outline,
            text: 'Take the mark off',
            onPressed: takeOff,
          ),
      ],
    ]);
    final about = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 3,
      children: [
        if (title == null)
          Text(
            'Words gone with the message',
            style: muted.copyWith(fontSize: 16, fontStyle: FontStyle.italic),
          )
        else
          Text(
            title,
            maxLines: 5,
            overflow: TextOverflow.ellipsis,
            style: isReplaced
                ? muted.copyWith(
                    fontSize: 16,
                    decoration: TextDecoration.lineThrough,
                    decorationColor: palette.muted,
                  )
                : const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
        if (from != null)
          Text(from, maxLines: 2, overflow: TextOverflow.ellipsis, style: muted)
        else if (message == null && title != null)
          Text(
            'The message was deleted',
            style: muted.copyWith(fontStyle: FontStyle.italic),
          ),
        Row(
          spacing: 6,
          children: [
            PersonPicture(
              id: mark.markedBy,
              name: mark.markedByName,
              size: 18,
              takesFocus: false,
            ),
            Expanded(
              child: Text(
                '${isMine ? 'You' : mark.markedByName} marked it, $day',
                style: muted.copyWith(fontSize: 14),
              ),
            ),
          ],
        ),
      ],
    );
    return Material(
      color: isOpen ? palette.panel : Colors.transparent,
      borderRadius: palette.corners,
      clipBehavior: Clip.antiAlias,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  container: true,
                  button: message != null,
                  selected: isOpen,
                  label: [
                    title ?? 'Words gone with the message',
                    isReplaced ? 'replaced' : 'decided',
                    if (message == null && title != null)
                      'the message was deleted',
                    'marked by ${isMine ? 'you' : mark.markedByName} $day',
                    ?place,
                  ].join(', '),
                  child: InkWell(
                    focusNode: focus,
                    onTap: onPressed,
                    child: ExcludeSemantics(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(8, 10, 4, 10),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 12,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 3),
                              child: Icon(
                                decisionIcon,
                                size: 18,
                                color: palette.muted,
                              ),
                            ),
                            Expanded(child: about),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                if (mark.replacedBy case final id?)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(30, 0, 4, 6),
                    child: TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: palette.text,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        alignment: AlignmentDirectional.centerStart,
                        minimumSize: Size(
                          48,
                          Theme.of(context).platform == TargetPlatform.android
                              ? 40
                              : 26,
                        ),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () => onNewer(id),
                      child: Text(
                        switch (newer) {
                          final newer? =>
                            'Now: ${titleOf(session, newer) ?? 'a newer decision'}',
                          null => 'Now: a newer decision',
                        },
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.normal,
                          decoration: TextDecoration.underline,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (menu.isNotEmpty)
            MenuAnchor(
              menuChildren: menu,
              builder: (context, controller, _) => IconButton(
                tooltip: 'Decision options',
                color: palette.muted,
                icon: const Icon(Icons.more_horiz),
                onPressed: () =>
                    controller.isOpen ? controller.close() : controller.open(),
              ),
            ),
        ],
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({
    required this.icon,
    required this.title,
    this.text,
    this.action,
  });

  final IconData icon;
  final String title;
  final String? text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: EdgeInsets.all(context.palette.threadInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          Icon(icon, size: 28),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
          ),
          if (text case final text?)
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15, color: context.palette.muted),
            ),
          ?action,
        ],
      ),
    ),
  );
}
