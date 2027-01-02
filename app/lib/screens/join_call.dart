import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../state/session.dart';

/// Joins the call in [channel], and leaves the one that this person is in.
///
/// Asks first if that would end a share, because choosing the window and its settings
/// again takes time. Answers whether they went ahead.
Future<bool> joinCall(
  BuildContext context,
  Session session,
  Channel channel, {

  /// Starts with the microphone off, for someone who did not ask for it just now.
  bool isMuted = false,
}) async {
  bool isSharing() =>
      session.calls.state.value.shares.any((share) => share.isMine);
  if (isSharing()) {
    final goes = await showDialog<bool>(
      context: context,
      // The second click of a double click lands beside it.
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: Text('Stop sharing and move to ${channel.name}?'),
        content: const Text('Everyone who watches your screen loses it.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Move'),
          ),
          // So that pressing Enter twice moves nobody.
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Stay here'),
          ),
        ],
      ),
    );
    if (goes != true) return false;
  }
  unawaited(session.joinCall(channel, isMuted: isMuted));
  return true;
}
