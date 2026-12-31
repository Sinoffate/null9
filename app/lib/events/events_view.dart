import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../permissions/parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import '../theme/reading.dart';
import 'event_clock.dart';
import 'event_parts.dart';
import 'event_words.dart';
import 'plan_window.dart';
import 'planned_event.dart';

/// Opens the window to plan an event.
class PlanButton extends StatelessWidget {
  const PlanButton(this.session, {super.key});

  final Session session;

  @override
  Widget build(BuildContext context) => FilledButton.icon(
    onPressed: () => unawaited(showPlanWindow(context, session)),
    icon: const Icon(Icons.add, size: 20),
    label: const Text('Plan an event'),
  );
}

/// The events of the server on screen, the next one first.
class EventsView extends StatelessWidget {
  const EventsView({
    super.key,
    required this.session,
    required this.onOpen,
    required this.onJoin,
    this.hasButton = false,
  });

  final Session session;
  final ValueChanged<PlannedEvent> onOpen;
  final ValueChanged<Channel> onJoin;

  /// Whether the button to plan one stands below the events. The title has it otherwise.
  final bool hasButton;

  static const _widest = 820.0;

  Widget _list(BuildContext context, List<PlannedEvent> events, DateTime now) {
    final running = [
      for (final event in events)
        if (event.isRunning(now)) event,
    ];
    final others = [
      for (final event in events)
        if (!event.isRunning(now) && !event.isOver(now)) event,
    ];
    final today = [
      ...running,
      ...others.where((event) => isByToday(event.startsAt, now)),
    ];
    final later = [...others.where((event) => !isByToday(event.startsAt, now))];
    if (today.isEmpty && later.isEmpty) return _nothing(context);
    return ListView(
      padding: context.palette.page(),
      children: [
        for (final (heading, some) in [('Today', today), ('Later', later)])
          if (some.isNotEmpty) ...[
            Semantics(header: true, child: Muted(heading, size: 15)),
            const SizedBox(height: 10),
            for (final event in some)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: _widest),
                    child: _EventCard(
                      key: ValueKey(event.id),
                      session: session,
                      event: event,
                      now: now,
                      onOpen: () => onOpen(event),
                      onJoin: onJoin,
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 8),
          ],
      ],
    );
  }

  Widget _nothing(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 430),
        padding: const EdgeInsets.all(28),
        decoration: BoxDecoration(
          border: Border.all(color: context.palette.line),
          borderRadius: context.palette.corners,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            const Icon(eventsIcon, size: 30),
            const Text(
              'Nothing is planned',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            Text(
              session.canPlanEvents
                  ? 'Pick a time, and others can say that they come.'
                  : 'When someone plans a game night, it shows here.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15, color: context.palette.muted),
            ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => EventClock(
    events: session.events,
    builder: (context, now) {
      final serverId = session.serverId;
      final events = session.events.of(serverId);
      final problem = session.events.problemOf(serverId);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (problem != null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Note(
                title: 'The events could not be loaded.',
                text: problem,
                action: OutlinedButton(
                  onPressed: () => unawaited(session.events.load(serverId!)),
                  child: const Text('Try again'),
                ),
              ),
            ),
          Expanded(
            child: events != null
                ? _list(context, events, now)
                : !session.showsEvents
                ? const Center(child: Text('This server has no events yet.'))
                : problem == null
                ? const Center(child: Text('Loading events…'))
                : const SizedBox.shrink(),
          ),
          if (hasButton && session.canPlanEvents)
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: context.palette.line)),
              ),
              child: PlanButton(session),
            ),
        ],
      );
    },
  );
}

class _EventCard extends StatelessWidget {
  const _EventCard({
    super.key,
    required this.session,
    required this.event,
    required this.now,
    required this.onOpen,
    required this.onJoin,
  });

  final Session session;
  final PlannedEvent event;
  final DateTime now;
  final VoidCallback onOpen;
  final ValueChanged<Channel> onJoin;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final muted = TextStyle(fontSize: 15, color: palette.muted);
    final isRunning = event.isRunning(now);
    final buttons = event.isCalledOff
        ? const <Widget>[]
        : [
            if (!isRunning) ComingButton(session, event),
            EventMenu(session, event),
          ];
    final join = isRunning ? JoinEvent(session, event, onJoin: onJoin) : null;
    final about = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 5,
      children: [
        Text(
          StreamerScope.safeText(context, event.title),
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        Wrap(
          spacing: 8,
          children: [
            Text(
              eventTimeText(context, event, now, hasDay: false),
              style: muted,
            ),
            EventPlace(session, event, style: muted),
          ],
        ),
        if (event.isCalledOff)
          CalledOff(session, event)
        else
          EventPeople(session, event),
      ],
    );
    return Semantics(
      container: true,
      child: Material(
        color: palette.panel,
        borderRadius: palette.corners,
        child: InkWell(
          borderRadius: palette.corners,
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: LayoutBuilder(
              builder: (context, size) {
                final isNarrow =
                    size.maxWidth < ReadingScope.room(context, 520);
                return Row(
                  crossAxisAlignment: isNarrow
                      ? CrossAxisAlignment.start
                      : CrossAxisAlignment.center,
                  spacing: 14,
                  children: [
                    DateBlock(
                      event.startsAt,
                      isToday: DateUtils.isSameDay(event.startsAt, now),
                    ),
                    Expanded(
                      child: isNarrow && buttons.isNotEmpty
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              spacing: 10,
                              children: [
                                about,
                                if (join == null)
                                  Wrap(spacing: 8, children: buttons)
                                else
                                  Row(
                                    children: [
                                      Expanded(child: join),
                                      ...buttons,
                                    ],
                                  ),
                              ],
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              spacing: 5,
                              children: [about, ?join],
                            ),
                    ),
                    if (!isNarrow) ...buttons,
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
