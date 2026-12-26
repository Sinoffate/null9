import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'parts.dart';

/// Shows who is on the server on screen, and who of them is online.
Future<void> showPeopleDialog(BuildContext context, Session session) =>
    showDialog<void>(
      context: context,
      builder: (_) => _PeopleDialog(session: session),
    );

class _PeopleDialog extends StatelessWidget {
  const _PeopleDialog({required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('People'),
    content: SizedBox(
      width: 360,
      height: 480,
      child: ListenableBuilder(
        listenable: session,
        builder: (context, _) {
          final isKnown = session.onlineCount != null;
          final online = <Member>[];
          final away = <Member>[];
          for (final member in session.members) {
            (session.isOnline(member.id) ? online : away).add(member);
          }
          return CustomScrollView(
            slivers: [
              for (final (title, people) in [
                ('Online', online),
                // Nobody is away before the server said who is online.
                (isKnown ? 'Away' : null, away),
              ])
                if (people.isNotEmpty) ...[
                  if (title != null)
                    SliverToBoxAdapter(
                      child: _Title('$title, ${people.length}'),
                    ),
                  SliverList.builder(
                    itemCount: people.length,
                    itemBuilder: (_, index) => _Person(people[index]),
                  ),
                ],
            ],
          );
        },
      ),
    ),
    actions: [
      FilledButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Done'),
      ),
    ],
  );
}

class _Title extends StatelessWidget {
  const _Title(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text(
        text,
        style: TextStyle(fontSize: 14, color: context.palette.muted),
      ),
    ),
  );
}

class _Person extends StatelessWidget {
  const _Person(this.member);

  final Member member;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        spacing: 11,
        children: [
          Avatar(id: member.id, name: member.displayName, size: 30),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(member.displayName, style: const TextStyle(fontSize: 16)),
                Text(
                  '@${member.username}',
                  style: TextStyle(fontSize: 13, color: context.palette.muted),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
