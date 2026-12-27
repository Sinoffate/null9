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
    title: Row(
      children: [
        const Expanded(child: Text('People')),
        IconButton(
          tooltip: 'Close the people list',
          onPressed: () => Navigator.pop(context),
          icon: const Icon(Icons.close),
        ),
      ],
    ),
    content: SizedBox(
      width: 360,
      height: 480,
      child: PeopleList(session: session, settings: settings, channel: channel),
    ),
  ),
);
