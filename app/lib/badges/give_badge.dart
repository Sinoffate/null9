import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../permissions/parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'badge_api.dart';
import 'badge_parts.dart';
import 'make_badge.dart';

/// Gives someone on the server on screen a badge. [badgeId] is chosen at first. True once it
/// is done.
Future<bool> giveBadge(
  BuildContext context,
  Session session,
  String userId, {
  String? badgeId,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) =>
          _GiveDialog(session: session, userId: userId, badgeId: badgeId),
    ) ??
    false;

class _GiveDialog extends StatefulWidget {
  const _GiveDialog({
    required this.session,
    required this.userId,
    required this.badgeId,
  });

  final Session session;
  final String userId;
  final String? badgeId;

  @override
  State<_GiveDialog> createState() => _GiveDialogState();
}

class _GiveDialogState extends State<_GiveDialog> {
  /// As on the server.
  static const _longest = 150;

  /// So that another server on screen changes nothing here.
  late final _serverId = widget.session.serverId!;
  late final _server = widget.session.server?.name ?? 'the server';
  late final _own = widget.session.emojiOf(_serverId);
  final _reason = TextEditingController();
  List<ServerBadge>? _badges;
  Set<String> _before = const {};
  late String? _chosen = widget.badgeId;
  String? _problem;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final api = widget.session.api.badges;
    try {
      final (badges, theirs) = await (
        api.badges(_serverId),
        api.of(_serverId, widget.userId),
      ).wait;
      if (!mounted) return;
      setState(() {
        _badges = badges;
        _before = theirs?.givenBefore ?? const {};
        _problem = null;
      });
    } on ParallelWaitError<
      (List<ServerBadge>?, PersonBadges?),
      (AsyncError?, AsyncError?)
    > catch (error) {
      final cause = error.errors.$1?.error ?? error.errors.$2?.error;
      if (cause is! ApiException) rethrow;
      if (mounted) setState(() => _problem = cause.message);
    }
  }

  Future<void> _make() async {
    final made = await makeBadge(context, widget.session);
    if (made == null || !mounted) return;
    setState(() {
      _badges = [...?_badges, made];
      _chosen = made.id;
    });
  }

  Widget _choice(ServerBadge badge) {
    final palette = context.palette;
    final wasGiven = _before.contains(badge.id);
    final isChosen = badge.id == _chosen && !wasGiven;
    void choose() => setState(() => _chosen = badge.id);
    return Semantics(
      key: ValueKey(badge.id),
      container: true,
      inMutuallyExclusiveGroup: true,
      checked: isChosen,
      enabled: !wasGiven,
      label: wasGiven ? '${badge.name}, given before' : badge.name,
      onTap: wasGiven ? null : choose,
      excludeSemantics: true,
      child: OutlinedButton(
        onPressed: wasGiven ? null : choose,
        style: OutlinedButton.styleFrom(
          alignment: Alignment.centerLeft,
          foregroundColor: palette.text,
          disabledForegroundColor: palette.muted,
          side: BorderSide(
            color: isChosen ? palette.accent : palette.line,
            width: isChosen ? 2 : 1,
          ),
        ),
        child: Row(
          spacing: 10,
          children: [
            BadgeSymbol(badge.symbol, own: _own),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    badge.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (wasGiven) const Muted('Given before', size: 13),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final isMe = widget.userId == session.account.id;
    final name = session.nameOf(widget.userId, serverId: _serverId);
    final reason = _reason.text.trim();
    final problem = tooLong(reason, _longest);
    final badges = _badges;
    final chosen = badges
        ?.where((one) => one.id == _chosen && !_before.contains(one.id))
        .firstOrNull;
    return ActionDialog(
      session: session,
      title: isMe ? 'Give yourself a badge' : 'Give $name a badge',
      action: 'Give it',
      onAction: chosen == null || reason.isEmpty || problem != null
          ? null
          : () => session.api.badges.give(
              _serverId,
              widget.userId,
              chosen.id,
              reason,
            ),
      children: [
        if (_problem case final problem?)
          Note(
            text: problem,
            action: OutlinedButton(
              onPressed: _load,
              child: const Text('Try again'),
            ),
          )
        else if (badges == null)
          const Text('Loading…')
        else
          _InColumns(
            children: [
              for (final badge in badges) _choice(badge),
              if (badges.length < mostBadges)
                OutlinedButton.icon(
                  onPressed: _make,
                  style: OutlinedButton.styleFrom(
                    alignment: Alignment.centerLeft,
                  ),
                  icon: const Icon(Icons.add),
                  label: const Text('New badge'),
                ),
            ],
          ),
        LabelledField(
          label: 'What for',
          controller: _reason,
          help: problem,
          onChanged: (_) => setState(() {}),
        ),
        Muted(
          '${isMe ? 'You are' : '$name is'} asked first. Until then, nobody '
          'else sees it. After that, every member of $_server can.',
        ),
      ],
    );
  }
}

/// Two beside each other, or one on a phone.
class _InColumns extends StatelessWidget {
  const _InColumns({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.sizeOf(context).width < 620) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: children,
      );
    }
    return Column(
      spacing: 8,
      children: [
        for (var i = 0; i < children.length; i += 2)
          Row(
            spacing: 8,
            children: [
              Expanded(child: children[i]),
              Expanded(
                child: i + 1 < children.length
                    ? children[i + 1]
                    : const SizedBox.shrink(),
              ),
            ],
          ),
      ],
    );
  }
}
