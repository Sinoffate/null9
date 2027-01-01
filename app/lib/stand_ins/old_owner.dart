import 'package:material_ui/material_ui.dart';

import '../permissions/parts.dart' show Muted;
import '../state/session.dart';
import 'models.dart';
import 'stand_in_words.dart';

/// Set if this person took the server on screen over from [userId], who can still take it
/// back. Until then the server refuses to remove them.
WayBack? oldOwnerHere(Session session, String userId) {
  final way = session.standIns.wayBackOn(session.serverId ?? '');
  return way?.oldOwner.id == userId ? way : null;
}

/// Why two entries of a menu can't be pressed.
class WayBackReason extends StatelessWidget {
  const WayBackReason(this.way, {super.key});

  final WayBack way;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 260),
      child: Muted(
        '${way.oldOwner.displayName} owned this server before, and can\'t be '
        'removed for ${daysText(way.daysLeft)}.',
      ),
    ),
  );
}
