import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../notifications/level_picker.dart';
import '../notifications/notification_settings.dart';
import '../profiles/person_picture.dart';
import '../theme/palette.dart';

/// Who someone is, and the name of a server where both of them are.
typedef FollowedPerson = ({String name, String server});

/// Everyone whose streams the person hears about, for the page about notifications.
class FollowList extends StatelessWidget {
  const FollowList({super.key, required this.store, required this.find});

  final NotificationSettingsStore store;

  /// Null for someone who shares no server with the person any more.
  final FollowedPerson? Function(String userId) find;

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(fontSize: 14, color: context.palette.muted);
    final people =
        [
          for (final id
              in store.settings.value.streamFollows ?? const <String>{})
            (id: id, who: find(id)),
        ]..sort((a, b) {
          // Those without a name go last.
          String key(FollowedPerson? who) =>
              who == null ? '1' : '0${who.name.toLowerCase()}';
          return key(a.who).compareTo(key(b.who));
        });
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Semantics(
            header: true,
            child: Text(
              'Tell me when they go live',
              style: context.palette.heading(18),
            ),
          ),
          if (people.isEmpty)
            Text(
              'Nobody yet. Open the menu of a person, and choose “Tell me when they go '
              'live” under “Only for you”.',
              style: muted,
            )
          else ...[
            Text(
              'Only you see this list in Null9, and nobody is told that they are on it. '
              'Whoever runs this server can read it.',
              style: muted,
            ),
            for (final (:id, :who) in people) _row(context, id, who, muted),
            Text(
              'Not during do not disturb, and not for a channel that you muted or set to '
              'Nothing.',
              style: muted,
            ),
          ],
        ],
      ),
    );
  }

  Widget _row(
    BuildContext context,
    String id,
    FollowedPerson? who,
    TextStyle muted,
  ) {
    final name = who?.name ?? 'Someone who shares no server with you';
    return Row(
      spacing: 12,
      children: [
        PersonPicture(id: id, name: who?.name ?? '?', size: 32),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, style: const TextStyle(fontSize: 16)),
              if (who != null) Text(who.server, style: muted),
            ],
          ),
        ),
        IconButton(
          tooltip: who == null
              ? 'Stop following this person'
              : 'Stop following $name',
          onPressed: () => unawaited(
            saveSetting(context, () => store.followStreams(id, false)),
          ),
          icon: const Icon(Icons.close),
        ),
      ],
    );
  }
}
