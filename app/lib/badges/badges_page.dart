import 'package:material_ui/material_ui.dart';

import '../permissions/parts.dart';
import '../profiles/person_picture.dart';
import '../screens/menu_parts.dart';
import '../state/session.dart';
import 'badge_api.dart';
import 'badge_parts.dart';
import 'give_badge.dart';
import 'make_badge.dart';

/// The badges of the server on screen, for people who may make and give them.
class BadgesPage extends StatelessWidget {
  const BadgesPage({super.key, required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) {
    final serverId = session.serverId!;
    return Loaded<List<ServerBadge>>(
      load: () => session.api.badges.badges(serverId),
      version: (serverId, session.server?.seq),
      builder: (context, badges, reload) =>
          _List(session: session, badges: badges, reload: reload),
    );
  }
}

class _List extends StatelessWidget {
  const _List({
    required this.session,
    required this.badges,
    required this.reload,
  });

  final Session session;
  final List<ServerBadge> badges;
  final AsyncCallback reload;

  Future<void> _make(BuildContext context) async {
    if (await makeBadge(context, session) != null) await reload();
  }

  Future<void> _change(BuildContext context, ServerBadge badge) async {
    if (await changeBadge(context, session, badge)) await reload();
  }

  Future<void> _give(BuildContext context, ServerBadge badge) async {
    final userId = await pickPerson(
      context,
      session,
      title: 'Give "${badge.name}" to',
    );
    if (userId == null || !context.mounted) return;
    if (await giveBadge(context, session, userId, badgeId: badge.id)) {
      await reload();
    }
  }

  Future<void> _delete(BuildContext context, ServerBadge badge) async {
    final serverId = session.serverId!;
    final isDone = await askFirst(
      context,
      session,
      title: 'Delete "${badge.name}"?',
      text: badge.isGiven
          ? "It leaves the profiles of everyone who has it. This can't be "
                'undone.'
          : "Nobody has it yet. This can't be undone.",
      action: 'Delete it',
      onAction: () => session.api.badges.delete(serverId, badge.id),
    );
    if (isDone) await reload();
  }

  Widget _row(BuildContext context, ServerBadge badge) => Row(
    key: ValueKey(badge.id),
    spacing: 16,
    children: [
      BadgeSymbol(
        badge.symbol,
        own: session.emojiOf(session.serverId),
        size: 26,
      ),
      Expanded(
        child: PermissionRow(
          title: badge.name,
          detail: badge.isGiven ? 'Given' : 'Not given yet',
          keepsBeside: true,
          control: MenuAnchor(
            menuChildren: menuGroups([
              [
                if (badge.isGiven)
                  MenuRow(
                    icon: Icons.people_outline,
                    text: 'Who has it…',
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => _Holders(session: session, badge: badge),
                    ),
                  ),
                MenuRow(
                  icon: badgeIcon,
                  text: 'Give it to someone…',
                  onPressed: () => _give(context, badge),
                ),
                if (!badge.isGiven)
                  MenuRow(
                    icon: Icons.edit_outlined,
                    text: 'Change…',
                    onPressed: () => _change(context, badge),
                  ),
              ],
              [
                MenuRow(
                  icon: Icons.delete_outline,
                  text: 'Delete…',
                  isHarmful: true,
                  onPressed: () => _delete(context, badge),
                ),
              ],
            ]),
            builder: (_, menu, _) => IconButton(
              tooltip: 'Options for ${badge.name}',
              onPressed: () => menu.isOpen ? menu.close() : menu.open(),
              icon: const Icon(Icons.more_horiz),
            ),
          ),
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 16,
    children: [
      if (badges.isEmpty) ...[
        const SectionTitle('No badges yet'),
        const Muted('Make one up for something your group laughs about.'),
      ],
      if (badges.length >= mostBadges)
        const Text(
          'There is no room for more badges. Delete one first.',
          style: TextStyle(fontSize: 16),
        )
      else
        FilledButton.icon(
          onPressed: () => _make(context),
          icon: const Icon(Icons.add),
          label: const Text('New badge'),
        ),
      Column(children: [for (final badge in badges) _row(context, badge)]),
    ],
  );
}

/// Everyone who was given a badge. Someone who refused, hid or never answered it looks the
/// same, so that nobody has to explain a no.
class _Holders extends StatelessWidget {
  const _Holders({required this.session, required this.badge});

  final Session session;
  final ServerBadge badge;

  Widget _row(
    BuildContext context,
    String serverId,
    BadgeHolder holder,
    AsyncCallback reload,
  ) {
    final name = session.nameOf(holder.userId, serverId: serverId);
    return Padding(
      key: ValueKey(holder.userId),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        spacing: 12,
        children: [
          PersonPicture(id: holder.userId, name: name, size: 28),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: const TextStyle(fontSize: 16)),
                Muted(switch (holder.givenAt) {
                  final day? => MaterialLocalizations.of(
                    context,
                  ).formatShortDate(day),
                  null => 'Not shown',
                }),
              ],
            ),
          ),
          OutlinedButton(
            onPressed: () => _takeAway(context, serverId, holder, reload),
            child: Text(
              'Take away…',
              semanticsLabel: 'Take it away from $name',
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _takeAway(
    BuildContext context,
    String serverId,
    BadgeHolder holder,
    AsyncCallback reload,
  ) async {
    final name = session.nameOf(holder.userId, serverId: serverId);
    final isDone = await askFirst(
      context,
      session,
      title: 'Take "${badge.name}" away from $name?',
      text: "It can't be given to them again.",
      action: 'Take it away',
      onAction: () =>
          session.api.badges.takeAway(serverId, holder.userId, badge.id),
    );
    if (isDone) await reload();
  }

  @override
  Widget build(BuildContext context) {
    final serverId = session.serverId!;
    return AlertDialog(
      title: Text(badge.name),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: Loaded<List<BadgeHolder>>(
          load: () => session.api.badges.people(serverId, badge.id),
          version: serverId,
          builder: (context, holders, reload) => holders.isEmpty
              ? const Text('Nobody has it.')
              : Column(
                  children: [
                    for (final holder in holders)
                      _row(context, serverId, holder, reload),
                  ],
                ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
