import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../permissions/parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'badge_api.dart';
import 'badge_parts.dart';
import 'offer_window.dart';

/// The badges that someone shows on the server on screen, and what this person can do about
/// their own. Takes no room without any.
class BadgesOnProfile extends StatefulWidget {
  const BadgesOnProfile({
    super.key,
    required this.session,
    required this.userId,
  });

  final Session session;
  final String userId;

  @override
  State<BadgesOnProfile> createState() => _BadgesOnProfileState();
}

class _BadgesOnProfileState extends State<BadgesOnProfile> {
  late final _serverId = widget.session.serverId!;
  late final bool _isMe = widget.userId == widget.session.account.id;
  late final List<StreamSubscription<Object?>> _news;
  List<GivenBadge> _badges = const [];
  String? _openId;
  bool _isBusy = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    final session = widget.session;
    _news = [
      session.profileChanges
          .where((userId) => userId == widget.userId)
          .listen((_) => _load()),
      if (_isMe)
        session.badgeChanges
            .where((serverId) => serverId == _serverId)
            .listen((_) => _load()),
      // It also tells of a badge that was deleted.
      session.serverChanges
          .where((serverId) => serverId == _serverId)
          .listen((_) => _load()),
      session.reconnections.listen((_) => _load()),
    ];
    unawaited(_load());
  }

  @override
  void dispose() {
    for (final one in _news) {
      unawaited(one.cancel());
    }
    super.dispose();
  }

  Future<void> _load() async {
    final PersonBadges? found;
    try {
      found = await widget.session.api.badges.of(_serverId, widget.userId);
    } on ApiException {
      // The profile says it if the server can't be reached.
      return;
    }
    if (mounted) setState(() => _badges = found?.all ?? const []);
  }

  /// Someone may have deleted the badge or taken it away. Loading them again shows that.
  Future<void> _unlessGone(Future<void> Function() change) async {
    try {
      await change();
    } on ApiException catch (error) {
      if (error.problem != ApiProblem.notFound) rethrow;
    }
  }

  Future<void> _show(GivenBadge badge, {required bool isShown}) async {
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      await _unlessGone(
        () => widget.session.api.badges.show(badge.id, isShown: isShown),
      );
      await _load();
    } on ApiException catch (error) {
      _problem = error.message;
    }
    if (mounted) setState(() => _isBusy = false);
  }

  Future<void> _refuse(GivenBadge badge) async {
    final session = widget.session;
    final isDone = await askToRefuse(
      context,
      session,
      badge,
      () => _unlessGone(() => session.api.badges.refuse(badge.id)),
    );
    if (isDone) await _load();
  }

  List<Widget> _actions(GivenBadge badge) => [
    if (badge.state == BadgeState.shown)
      OutlinedButton.icon(
        onPressed: _isBusy ? null : () => _show(badge, isShown: false),
        icon: const Icon(Icons.visibility_off_outlined),
        label: const Text('Hide it'),
      )
    else
      OutlinedButton.icon(
        onPressed: _isBusy ? null : () => _show(badge, isShown: true),
        icon: const Icon(Icons.visibility_outlined),
        label: const Text('Show it'),
      ),
    OutlinedButton(
      onPressed: _isBusy ? null : () => _refuse(badge),
      child: Text(
        badge.state == BadgeState.waiting ? 'No, thanks…' : 'Give it back…',
      ),
    ),
  ];

  Widget _chip(GivenBadge badge) {
    final palette = context.palette;
    final isOpen = badge.id == _openId;
    final (sign, word) = switch (badge.state) {
      BadgeState.shown => (null, null),
      BadgeState.hidden => (Icons.visibility_off_outlined, 'hidden'),
      BadgeState.waiting => (Icons.help_outline, 'waits for your answer'),
    };
    void open() => setState(() {
      _openId = isOpen ? null : badge.id;
      _problem = null;
    });
    return Semantics(
      key: ValueKey(badge.id),
      container: true,
      button: true,
      expanded: isOpen,
      label: [
        badge.name,
        badge.reason,
        if (badge.givenByName case final name?) 'from $name',
        ?word,
      ].join(', '),
      onTap: open,
      excludeSemantics: true,
      child: OutlinedButton(
        onPressed: open,
        style: OutlinedButton.styleFrom(
          foregroundColor: sign == null ? palette.text : palette.muted,
          side: BorderSide(
            color: isOpen ? palette.accent : palette.line,
            width: isOpen ? 2 : 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            BadgeSymbol(
              badge.symbol,
              own: widget.session.emojiOf(_serverId),
              size: 18,
            ),
            Flexible(child: Text(badge.name)),
            if (sign != null) Icon(sign, size: 18),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Viewers of a stream are others too.
    final isWatched = StreamerScope.hidesDetails(context);
    final badges = [
      for (final badge in _badges)
        if (!isWatched || badge.state == BadgeState.shown) badge,
    ];
    if (badges.isEmpty) return const SizedBox.shrink();
    final open = badges.where((one) => one.id == _openId).firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Semantics(
          header: true,
          label: 'Badges, ${badges.length}',
          excludeSemantics: true,
          child: const Muted('Badges'),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [for (final badge in badges) _chip(badge)],
        ),
        if (open != null)
          BadgeCard(
            open,
            own: widget.session.emojiOf(_serverId),
            actions: _isMe ? _actions(open) : const [],
          ),
        if (_problem case final problem?) Problem(problem),
      ],
    );
  }
}
