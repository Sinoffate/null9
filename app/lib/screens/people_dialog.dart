import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../state/session.dart';
import '../state/settings.dart';
import 'people_list.dart';

/// Shows who is on the server on screen, or who can see [channel], where a sidebar has no room.
Future<void> showPeopleDialog(
  BuildContext context,
  Session session,
  Settings settings, {
  Channel? channel,
}) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('People'),
    content: SizedBox(
      width: 360,
      height: 480,
      child: PeopleList(session: session, settings: settings, channel: channel),
    ),
    actions: [
      FilledButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Done'),
      ),
    ],
  ),
);
