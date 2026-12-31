import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../direct/direct_parts.dart';
import '../permissions/names.dart';
import '../screens/menu_parts.dart';
import '../state/session.dart';
import 'friends.dart';

/// What being friends means, where someone agrees to it.
const aboutFriends =
    'Friends see each other in their lists, and can write to each other '
    'without asking first.';

/// The one thing to do about being friends with [userId], for a menu or a button. Null for
/// the person themselves, someone they blocked, and where there are no friends.
({IconData icon, String text, bool isEnd, VoidCallback act})? friendAction(
  BuildContext context,
  Session session,
  String userId,
  String name,
) {
  final friends = session.friends;
  if (friends?.lists == null ||
      userId == session.account.id ||
      session.hasBlocked(userId)) {
    return null;
  }
  return switch (friends!.withPerson(userId)) {
    Friendship.none => (
      icon: Icons.person_add_alt_outlined,
      text: 'Add friend',
      isEnd: false,
      act: () => unawaited(askToBeFriends(context, session, {userId})),
    ),
    Friendship.sent => (
      icon: Icons.undo,
      text: 'Take back friend request',
      isEnd: true,
      act: () => unawaited(tryDirect(context, () => friends.remove(userId))),
    ),
    Friendship.received => (
      icon: Icons.person_add_alt_outlined,
      text: 'Accept friend request',
      isEnd: false,
      act: () => unawaited(
        askThenDo(
          context,
          session,
          title: 'Be friends with $name?',
          action: 'Accept',
          isHarmful: false,
          onAction: () => friends.add(userId),
          children: const [Text(aboutFriends, style: TextStyle(fontSize: 16))],
        ),
      ),
    ),
    Friendship.friends => (
      icon: Icons.person_remove_outlined,
      text: 'Remove friend',
      isEnd: true,
      act: () => unawaited(showRemoveFriend(context, session, userId, name)),
    ),
  };
}

/// The same as an entry of a menu, or nothing.
List<Widget> friendActions(
  BuildContext context,
  Session session,
  String userId,
  String name,
) => [
  if (friendAction(context, session, userId, name) case final action?)
    MenuRow(icon: action.icon, text: action.text, onPressed: action.act),
];

/// Sends each of [userIds] a request, and says so. Answers whether all of them went out.
Future<bool> askToBeFriends(
  BuildContext context,
  Session session,
  Set<String> userIds,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final names = listed([
    for (final id in userIds) session.currentNameOf(id) ?? 'Someone',
  ]);
  final isDone = await tryDirect(context, () async {
    for (final id in userIds) {
      await session.friends!.add(id);
    }
  });
  if (isDone) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          'You asked $names. Friends can write to each other without asking '
          'first.',
        ),
      ),
    );
  }
  return isDone;
}

Future<void> showRemoveFriend(
  BuildContext context,
  Session session,
  String userId,
  String name,
) => askThenDo(
  context,
  session,
  title: 'Remove $name as a friend?',
  action: 'Remove',
  onAction: () => session.friends!.remove(userId),
  children: [
    Text(
      '$name is not told, but you are gone from their list too. Your '
      'conversation stays.',
      style: const TextStyle(fontSize: 16),
    ),
  ],
);
