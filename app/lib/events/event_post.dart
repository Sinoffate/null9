import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'event_clock.dart';
import 'event_parts.dart';
import 'event_spots.dart';
import 'event_words.dart';
import 'planned_event.dart';

/// An event as it stands between the messages of a text channel.
class EventPost extends StatelessWidget {
  const EventPost({
    super.key,
    required this.session,
    required this.event,
    this.onJoin,
  });

  final Session session;
  final PlannedEvent event;

  /// Null where nobody can join a call.
  final ValueChanged<Channel>? onJoin;

  @override
  Widget build(BuildContext context) =>
      EventClock(events: session.events, builder: _card);

  Widget _card(BuildContext context, DateTime now) {
    final palette = context.palette;
    final muted = TextStyle(fontSize: 14, color: palette.muted);
    const text = TextStyle(fontSize: 15);
    final isRunning = event.isRunning(now);
    final hasMoved =
        event.oldStartsAt != null && !event.isCalledOff && !isRunning;
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 430),
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          border: Border.all(color: palette.line),
          borderRadius: palette.corners,
        ),
        child: Semantics(
          container: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 6,
            children: [
              Row(
                spacing: 6,
                children: [
                  Icon(eventsIcon, size: 16, color: palette.muted),
                  Expanded(
                    child: Text(
                      isRunning
                          ? 'It has started'
                          : hasMoved
                          ? 'Event. The time has changed'
                          : 'Event',
                      style: muted,
                    ),
                  ),
                  EventMenu(session, event, isPost: true),
                ],
              ),
              Text(
                StreamerScope.safeText(context, event.title),
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              if (event.isCalledOff)
                CalledOff(session, event)
              else ...[
                Wrap(
                  spacing: 8,
                  children: [
                    Text(
                      eventTimeText(context, event, now, hasDay: true),
                      style: text,
                    ),
                    EventPlace(session, event, style: text),
                  ],
                ),
                if (event.spots case final spots?)
                  EventSpots(
                    session: session,
                    event: event,
                    spots: spots,
                    isOpen: !isRunning,
                  )
                else ...[
                  EventPeople(session, event),
                  if (!isRunning) ComingButton(session, event),
                ],
                if (onJoin case final onJoin? when isRunning)
                  JoinEvent(session, event, onJoin: onJoin),
                if (event.reminder case final reminder? when !isRunning)
                  ReminderSwitch(
                    session: session,
                    event: event,
                    isOn: reminder,
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
