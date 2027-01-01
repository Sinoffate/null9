import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../live_alerts/live_follows.dart';
import '../permissions/parts.dart';
import '../screens/message_tile.dart' show timeOf;
import '../screens/streams_view.dart' show channelsToStreamIn;
import '../state/session.dart';
import '../theme/palette.dart';
import 'event_parts.dart';
import 'event_words.dart';
import 'events_view.dart';
import 'plan_window.dart';
import 'planned_event.dart';

/// The most that one person can plan on a server, as there.
const mostStreamPlans = 5;

/// The voice channels in which this person can plan a stream. A temporary one is gone before
/// that.
List<Channel> channelsForStreamPlans(Session session) => [
  if (session.showsStreamPlans)
    for (final channel in channelsToStreamIn(session))
      if (channel.temporary == null) channel,
];

/// What this person plans to stream on the server on screen.
Iterable<PlannedEvent> _ownPlans(Session session) =>
    (session.events.of(session.serverId) ?? const []).where(
      (event) => event.isStream && event.madeBy == session.account.id,
    );

bool hasMostStreamPlans(Session session) {
  final now = session.events.now();
  return _ownPlans(session)
          .where((event) => !event.isCalledOff && !event.isOver(now))
          .length >=
      mostStreamPlans;
}

/// The one that a stream of this person in [channelId] would be now. Null if they planned
/// none there about this time.
PlannedEvent? ownPlanAbout(Session session, String? channelId) {
  final now = session.events.now();
  Duration away(PlannedEvent event) => event.startsAt.difference(now).abs();
  return session.events
      .inChannel(channelId)
      .where(
        (event) => event.madeBy == session.account.id && event.mayStart(now),
      )
      .fold(
        null,
        (nearest, event) =>
            nearest == null || away(event) < away(nearest) ? event : nearest,
      );
}

/// Asks for a reminder of a planned stream, and takes that back. Whoever plans it needs none.
class RemindButton extends StatefulWidget {
  const RemindButton(this.session, this.event, {super.key});

  final Session session;
  final PlannedEvent event;

  @override
  State<RemindButton> createState() => _RemindButtonState();
}

class _RemindButtonState extends State<RemindButton> {
  bool _isBusy = false;

  bool get _isOn => widget.event.reminder ?? false;

  /// What comes now, in the words of the message after the press.
  String _whatComes(BuildContext context) {
    if (LiveFollowsScope.maybeOf(context)?.remindsOfEvents == false) {
      return 'Your reminders are off, under Notifications in the settings';
    }
    final now = widget.session.events.now();
    final time = widget.event.startsAt.subtract(const Duration(minutes: 15));
    // The server sends none so late.
    if (!time.isAfter(now)) return 'You will be told when it starts';
    final day = dayText(time, now);
    final clock = timeOf(context, time);
    return switch (day) {
      'Today' => 'You will be reminded at $clock',
      'Tomorrow' => 'You will be reminded tomorrow at $clock',
      _ => 'You will be reminded on $day at $clock',
    };
  }

  Future<void> _press() async {
    final messenger = ScaffoldMessenger.of(context);
    final PlannedEvent(:id, :isComing) = widget.event;
    final events = widget.session.events;
    final serverId = widget.session.serverId!;
    final whatComes = _whatComes(context);
    final asks = !_isOn;
    setState(() => _isBusy = true);
    await tryBelow(messenger, widget.session, serverId, () async {
      if (asks && isComing) {
        await events.setReminder(serverId, id, on: true);
      } else {
        await events.answer(serverId, id, isComing: asks);
      }
      if (!asks || !messenger.mounted) return;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 5),
            persist: false,
            content: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '$whatComes\n',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const TextSpan(text: 'Others see that you want to watch.'),
                ],
              ),
            ),
            action: SnackBarAction(
              label: 'Undo',
              onPressed: () => unawaited(
                tryBelow(
                  messenger,
                  widget.session,
                  serverId,
                  () => events.answer(serverId, id, isComing: false),
                ),
              ),
            ),
          ),
        );
    });
    if (mounted) setState(() => _isBusy = false);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.event.madeBy == widget.session.account.id) {
      return const SizedBox.shrink();
    }
    final palette = context.palette;
    final onPressed = _isBusy ? null : () => unawaited(_press());
    return _isOn
        ? FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: palette.line,
              foregroundColor: palette.text,
            ),
            onPressed: onPressed,
            icon: const Icon(Icons.check, size: 20),
            label: const Text(
              "You'll be reminded",
              semanticsLabel: "You'll be reminded. Press to take it back",
            ),
          )
        : OutlinedButton.icon(
            onPressed: onPressed,
            icon: const Icon(Icons.notifications_outlined, size: 20),
            label: const Text('Remind me'),
          );
  }
}

/// Opens the window that plans a stream. Shows nothing for someone who may not.
class PlanStreamButton extends StatelessWidget {
  const PlanStreamButton(this.session, {super.key, this.isShort = false});

  final Session session;

  /// For beside the heading on a phone.
  final bool isShort;

  @override
  Widget build(BuildContext context) => channelsForStreamPlans(session).isEmpty
      ? const SizedBox.shrink()
      : OutlinedButton.icon(
          onPressed: () =>
              unawaited(showPlanWindow(context, session, isStream: true)),
          icon: const Icon(eventsIcon, size: 20),
          label: Text(
            isShort ? 'Plan' : 'Plan a stream',
            semanticsLabel: 'Plan a stream',
          ),
        );
}

/// The planned streams of the next two weeks, on the page with the streams. Shows nothing
/// while there are none and this person can't change that.
class StreamPlans extends StatelessWidget {
  const StreamPlans({
    super.key,
    required this.session,
    required this.onStart,
    required this.hasButton,
  });

  final Session session;

  /// Asks what to show for one of the person's own. Null while they can't stream.
  final ValueChanged<PlannedEvent>? onStart;

  /// Whether the button to plan one stands here. The title of the page has it otherwise.
  final bool hasButton;

  @override
  Widget build(BuildContext context) {
    final events = session.showsStreamPlans
        ? session.events.of(session.serverId)
        : null;
    if (events == null) return const SizedBox.shrink();
    final now = session.events.now();
    final end = DateTime(now.year, now.month, now.day + 14);
    final plans = [
      for (final event in events)
        if (event.isStream &&
            !event.isOver(now) &&
            event.startsAt.isBefore(end))
          event,
    ];
    if (plans.isEmpty && channelsForStreamPlans(session).isEmpty) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        const SizedBox(height: 12),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 4,
          children: [
            Semantics(
              header: true,
              child: Text('Planned', style: context.palette.heading(18)),
            ),
            if (hasButton)
              PlanStreamButton(session, isShort: true)
            else
              const Muted('The next two weeks, in your time'),
          ],
        ),
        if (plans.isEmpty)
          const Muted('Nobody has planned a stream.', size: 16),
        for (final event in plans)
          EventCard(
            key: ValueKey(event.id),
            session: session,
            event: event,
            now: now,
            isWithStreams: true,
            onStart: switch (onStart) {
              final onStart? when _mayStart(event, now) => () => onStart(event),
              _ => null,
            },
          ),
      ],
    );
  }

  bool _mayStart(PlannedEvent event, DateTime now) =>
      event.madeBy == session.account.id &&
      event.mayStart(now) &&
      channelsToStreamIn(session).any((one) => one.id == event.channelId);
}
