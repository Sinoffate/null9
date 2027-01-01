import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../state/session.dart';
import 'direct_messages.dart';
import 'direct_parts.dart';
import 'direct_words.dart';

/// What the choice means, without a name in it.
const aboutConnecting =
    'Messages then go straight between your devices, not through the server. People you '
    'accepted can see your internet address, which tells roughly where you are.';

/// Whether to ask in [chat] if this device may connect directly. Only once the other person
/// wrote something, because nothing would connect before.
bool asksToConnectIn(Session session, DirectChat chat) =>
    (session.readyDirect?.asksToConnect ?? false) &&
    !chat.isGroup &&
    chat.entries.any(
      (one) => one is DirectMessage && one.authorId != session.account.id,
    );

/// Asks before the first direct connection of all. Writing goes on beside it.
class AskToConnect extends StatelessWidget {
  const AskToConnect({super.key, required this.session, required this.chat});

  final Session session;
  final DirectChat chat;

  Future<void> _choose(BuildContext context, {required bool isOn}) async {
    final direct = session.readyDirect;
    if (direct == null) return;
    final isDone = await tryDirect(
      context,
      () => direct.setConnectDirectly(isOn),
    );
    // Connects now, and not with the next message.
    if (isDone && isOn) await chat.open();
  }

  @override
  Widget build(BuildContext context) {
    final name = nameOfChat(chat);
    return DirectCard(
      icon: Icons.swap_horiz,
      title: 'Connect directly to $name?',
      text:
          'While you are both online, messages then go straight between your devices '
          'instead of through the server. '
          '$name will be able to see your internet address, which tells roughly where '
          'you are. This counts for everyone you accepted. You can change it under '
          '“Direct messages” in the settings.',
      actions: [
        OutlinedButton(
          onPressed: () => unawaited(_choose(context, isOn: false)),
          child: const Text('Always use the server'),
        ),
        // Not in yellow, because this is the choice that shows an address.
        OutlinedButton(
          onPressed: () => unawaited(_choose(context, isOn: true)),
          child: const Text('Connect directly'),
        ),
      ],
    );
  }
}
