import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../permissions/lockdown.dart';
import '../permissions/server_settings.dart';
import '../screens/menu_parts.dart';
import '../screens/server_dialogs.dart';
import '../state/session.dart';
import 'daily_message.dart';

/// The menu of the server on screen, from its name at the top.
List<List<MenuAction>> serverMenu(
  BuildContext context,
  Session session, {
  required VoidCallback onSettings,
}) {
  final lockdown = [
    if (session.mayLockDown && session.lockdown == null)
      MenuAction(
        Icons.lock_outline,
        'Start a lockdown…',
        () => unawaited(showLockdownDialog(context, session)),
      ),
  ];
  // The rest comes with what is after 0.5.0.
  if (!session.triesLater) return [if (lockdown.isNotEmpty) lockdown];
  return [
    [
      if (session.serverPlaces.isNotEmpty)
        MenuAction(Icons.settings_outlined, 'Server settings', onSettings),
      if (session.server?.permissions.contains('create_invites') ?? false)
        MenuAction(
          Icons.person_add_alt,
          'Invite people',
          () => unawaited(showInviteDialog(context, session)),
        ),
    ],
    [...welcomeActions(context, session)],
    lockdown,
  ];
}

/// What can be read again.
List<MenuAction> welcomeActions(BuildContext context, Session session) => [
  if (session.welcomes.messageOf(session.serverId) != null)
    MenuAction(
      dailyMessageIcon,
      'Message of the day',
      () => unawaited(showDailyMessage(context, session)),
      sign: session.welcomes.newMessageOf(session.serverId) == null
          ? null
          : 'New',
    ),
];
