import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../permissions/parts.dart';
import '../permissions/ranks.dart';
import '../profiles/person_picture.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'event_clock.dart';
import 'event_parts.dart';
import 'event_words.dart';
import 'planned_event.dart';
import 'stream_plans.dart';

/// Everything about one event, and who comes.
class EventPage extends StatelessWidget {
  const EventPage({
    super.key,
    required this.session,
    required this.eventId,
    required this.onJoin,
  });

  final Session session;
  final String eventId;
  final ValueChanged<Channel> onJoin;

  @override
  Widget build(BuildContext context) => EventClock(
    events: session.events,
    builder: (context, now) {
      final event = session.events.find(session.serverId, eventId);
      if (event == null || event.isOver(now)) {
        return Center(
          child: Text(
            session.events.of(session.serverId) != null
                ? 'This event is not there any more.'
                : session.events.problemOf(session.serverId) ??
                      'Loading the event…',
          ),
        );
      }
      return Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
            padding: context.palette.page(),
            children: _parts(context, event, now),
          ),
        ),
      );
    },
  );

  List<Widget> _parts(BuildContext context, PlannedEvent event, DateTime now) {
    final palette = context.palette;
    const text = TextStyle(fontSize: 16);
    const gap = SizedBox(height: 14);
    final isRunning = event.isRunning(now);
    final planner = event.madeBy;
    return [
      Row(
        spacing: 14,
        children: [
          DateBlock(
            event.startsAt,
            isToday: DateUtils.isSameDay(event.startsAt, now),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Text(
                  StreamerScope.safeText(context, event.title),
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Muted(
                  eventTimeText(context, event, now, hasDay: true),
                  size: 15,
                ),
              ],
            ),
          ),
        ],
      ),
      gap,
      Wrap(
        spacing: 12,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (event.isStream) const StreamMark(),
          EventPlace(session, event, style: text),
        ],
      ),
      if (event.words.isNotEmpty) ...[
        gap,
        SelectableText(
          StreamerScope.safeText(context, event.words),
          style: text,
        ),
      ],
      gap,
      if (event.isCalledOff)
        CalledOff(session, event)
      else if (event.isStream)
        Align(
          alignment: Alignment.centerLeft,
          child: RemindButton(session, event),
        )
      else ...[
        if (isRunning)
          JoinEvent(session, event, onJoin: onJoin)
        else
          ComingButton(session, event),
        if (event.reminder case final reminder? when !isRunning)
          _ReminderSwitch(session: session, event: event, isOn: reminder),
      ],
      const SizedBox(height: 20),
      PageHeading(
        peopleText(event.people.length, isStream: event.isStream),
        size: 16,
      ),
      const SizedBox(height: 6),
      for (final id in event.people)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            spacing: 12,
            children: [
              PersonPicture(
                id: id,
                name: session.nameOf(id),
                size: 32,
                opensProfile: true,
              ),
              Expanded(
                child: Text(
                  id == session.account.id
                      ? '${session.nameOf(id)} (you)'
                      : session.nameOf(id),
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    color: palette.roleOnMain(session.colourRoleOf(id)?.color),
                  ),
                ),
              ),
            ],
          ),
        ),
      if (planner != null) ...[
        gap,
        Muted(
          planner == session.account.id
              ? 'Planned by you'
              : 'Planned by ${session.nameOf(planner)}',
          size: 15,
        ),
      ],
    ];
  }
}

class _ReminderSwitch extends StatefulWidget {
  const _ReminderSwitch({
    required this.session,
    required this.event,
    required this.isOn,
  });

  final Session session;
  final PlannedEvent event;
  final bool isOn;

  @override
  State<_ReminderSwitch> createState() => _ReminderSwitchState();
}

class _ReminderSwitchState extends State<_ReminderSwitch> {
  bool _isBusy = false;

  Future<void> _set(bool on) async {
    final session = widget.session;
    final serverId = session.serverId!;
    setState(() => _isBusy = true);
    await tryWithEvent(
      context,
      session,
      serverId,
      () => session.events.setReminder(serverId, widget.event.id, on: on),
    );
    if (mounted) setState(() => _isBusy = false);
  }

  @override
  Widget build(BuildContext context) => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    title: const Text(
      'Remind me 15 minutes before',
      style: TextStyle(fontSize: 16),
    ),
    value: widget.isOn,
    onChanged: _isBusy ? null : _set,
  );
}
