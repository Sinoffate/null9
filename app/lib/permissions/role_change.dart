import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';

import '../state/session.dart';
import 'confirm_change.dart';
import 'models.dart';
import 'names.dart';
import 'parts.dart';
import 'ranks.dart';

/// Asks before a role opens every private channel to its people, or takes something from them
/// whatever else allows it. Answers whether to go on.
///
/// [attempt] is a trial run. [opensAll] says that the role now always lets them see channels,
/// and [forbids] that it now says never about something.
Future<bool> confirmRoleChange(
  BuildContext context,
  Session session, {
  required bool opensAll,
  required bool forbids,
  required Future<RoleEffect> Function() attempt,
}) async {
  if (!opensAll && !forbids) return true;
  final messenger = ScaffoldMessenger.of(context);
  final RoleEffect effect;
  try {
    effect = await attempt();
  } on ApiException catch (error) {
    messenger.showSnackBar(
      SnackBar(content: Text(problemText(session, error))),
    );
    return false;
  }
  if (!opensAll && effect.people.every((person) => person.lost.isEmpty)) {
    return true;
  }
  if (!context.mounted) return false;
  return await showDialog<bool>(
        context: context,
        builder: (_) => _RoleChangeDialog(
          session: session,
          effect: effect,
          opensAll: opensAll,
          forbids: forbids,
        ),
      ) ??
      false;
}

class _RoleChangeDialog extends StatelessWidget {
  const _RoleChangeDialog({
    required this.session,
    required this.effect,
    required this.opensAll,
    required this.forbids,
  });

  final Session session;
  final RoleEffect effect;
  final bool opensAll;
  final bool forbids;

  @override
  Widget build(BuildContext context) {
    final gain = [
      for (final person in effect.people)
        if (person.gained.contains('view_channel')) person,
    ];
    final lose = [
      for (final person in effect.people)
        if (person.lost.isNotEmpty) person,
    ];
    final opened = [
      for (final id in effect.openedChannels)
        session.channelOf(id)?.name ?? 'a new channel',
    ];
    final count = opened.length == 1
        ? '1 private channel'
        : '${opened.length} private channels';
    return AlertDialog(
      title: Text(
        !opensAll
            ? 'Take this from ${peopleText(lose.length)}?'
            : opened.isEmpty
            ? 'Always show every channel?'
            : 'Open $count?',
      ),
      scrollable: true,
      content: SizedBox(
        width: 480,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            if (opensAll) ...[
              const Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: 'Always see channels and read them',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    TextSpan(
                      text:
                          ' opens every private channel to people with this role, '
                          'now and later. No channel can keep them out.',
                    ),
                  ],
                ),
                style: TextStyle(fontSize: 16),
              ),
              AffectedPeople(
                session: session,
                icon: Icons.done_all,
                text: switch (gain.length) {
                  0 => 'Nobody gains access now',
                  1 => '1 person gains access',
                  final count => '$count people gain access',
                },
                people: gain,
              ),
              if (opened.isNotEmpty)
                Text(
                  'Opens $count: ${listed(opened)}. They can also read what was '
                  'written there before.',
                  style: const TextStyle(fontSize: 16),
                ),
            ],
            if (lose.isNotEmpty)
              AffectedPeople(
                session: session,
                icon: Icons.block,
                isBad: true,
                text: lose.length == 1
                    ? '1 person loses something'
                    : '${lose.length} people lose something',
                people: lose,
                showsWhat: true,
              ),
            if (lose.any((person) => person.userId == session.account.id))
              const Text(
                'You will lose this too, and only someone who still has it can '
                'give it back.',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
            if (effect.hasMorePeople)
              const Text('More people are affected than are listed here.'),
            Muted(
              [
                if (forbids) 'The owner and administrators are not affected.',
                "Channels you can't see are not listed.",
              ].join(' '),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Go back'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(
            opensAll && opened.isNotEmpty
                ? 'Open them and save'
                : 'Save anyway',
          ),
        ),
      ],
    );
  }
}
