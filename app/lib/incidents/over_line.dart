import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../screens/message_tile.dart' show timeOf;
import '../screens/parts.dart' show dayInWords;
import '../state/session.dart';
import '../theme/palette.dart';
import 'incident_words.dart';
import 'timeline_tab.dart';

/// Stands in place of the message box once what broke works again.
class OverLine extends StatelessWidget {
  const OverLine({super.key, required this.session, required this.channel});

  final Session session;
  final Channel channel;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final incident = session.incidentOf(channel);
    final ended = incident?.endedAt;
    if (incident == null || ended == null) return const SizedBox.shrink();
    final now = DateTime.now();
    final since = [
      if (!isSameDay(ended, now))
        dayInWords(ended, withYear: ended.year != now.year),
      timeOf(context, ended),
    ].join(', ');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      constraints: const BoxConstraints(minHeight: 48),
      decoration: BoxDecoration(
        border: Border.all(color: palette.line),
        borderRadius: palette.corners,
      ),
      child: Row(
        spacing: 10,
        children: [
          Icon(Icons.lock_outline, size: 18, color: palette.muted),
          Expanded(
            child: Text(
              'This is over since $since',
              style: TextStyle(color: palette.muted),
            ),
          ),
          if (session.mayEnd(incident))
            TextButton(
              onPressed: () =>
                  unawaited(openIncidentAgain(context, session, incident)),
              child: const Text('Open again'),
            ),
        ],
      ),
    );
  }
}
