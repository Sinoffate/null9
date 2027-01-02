import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../message_body/message_body.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../tasks/tasks_view.dart' show TasksScope, taskIcon;
import '../theme/palette.dart';
import 'incident.dart';
import 'incident_parts.dart';
import 'incident_words.dart';
import 'incidents_scope.dart';
import 'write_up.dart';

/// A message that tells how something broke and works again.
class WriteUpCard extends StatelessWidget {
  const WriteUpCard({
    super.key,
    required this.session,
    required this.message,
    required this.writeUp,
  });

  final Session session;
  final Message message;
  final WriteUp writeUp;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final muted = TextStyle(fontSize: 14, color: palette.muted);
    final (:title, :text) = readWriteUp(message.body);
    final channel = session.channelHere(message.channelId);
    final timeline = switch (writeUp.incidentId) {
      final id? => session.channelOfIncident(id),
      null => null,
    };
    final showTimeline = IncidentsScope.of(context);
    final showTasks = TasksScope.of(context);
    final left =
        session.tasks
            .of(message.channelId)
            ?.open
            .where((task) => task.messageId == message.id)
            .length ??
        0;
    Widget line(IconData icon, String text) => Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        Icon(icon, size: 16, color: palette.muted),
        Flexible(child: Text(text, style: muted)),
      ],
    );
    return Semantics(
      container: true,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 480),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          border: Border.all(color: palette.line),
          borderRadius: palette.corners,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            line(Icons.check, 'It works again'),
            Text(
              StreamerScope.safeText(context, title),
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            line(
              Icons.schedule,
              spanText(
                writeUp.beganAt,
                writeUp.endedAt,
                now: DateTime.now(),
                has24Hours: MediaQuery.alwaysUse24HourFormatOf(context),
              ),
            ),
            if (text.isNotEmpty)
              MessageBody(
                text: text,
                mentionName: session.nameOf,
                hasMoments: true,
                hasSpoilers: true,
              ),
            if (left > 0 && channel != null && session.hasTasks(channel))
              TextButton.icon(
                onPressed: showTasks == null ? null : () => showTasks(channel),
                icon: const Icon(taskIcon, size: 18),
                label: Text(
                  left == 1 ? '1 task is left' : '$left tasks are left',
                ),
              ),
            if (timeline != null && showTimeline != null)
              OutlinedButton.icon(
                onPressed: () => showTimeline(timeline),
                icon: const Icon(timelineIcon, size: 18),
                label: const Text('Show the timeline'),
              ),
          ],
        ),
      ),
    );
  }
}
