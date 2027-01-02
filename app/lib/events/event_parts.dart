import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../live_alerts/live_follows.dart' show liveIcon;
import '../permissions/parts.dart';
import '../profiles/person_picture.dart';
import '../screens/menu_parts.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'event_words.dart';
import 'plan_window.dart';
import 'planned_event.dart';

/// The day of an event, as a leaf of a calendar.
class DateBlock extends StatelessWidget {
  const DateBlock(this.day, {super.key, required this.isToday});

  final DateTime day;
  final bool isToday;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final small = TextStyle(
      fontSize: 14,
      height: 1.2,
      color: isToday ? palette.onAccent : palette.text,
    );
    return Container(
      constraints: const BoxConstraints(minWidth: 62),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      decoration: BoxDecoration(
        color: isToday ? palette.accent : palette.line,
        borderRadius: palette.corners,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(shortWeekday(day), style: small),
          Text(
            '${day.day}',
            style: small.copyWith(fontSize: 22, fontWeight: FontWeight.bold),
          ),
          Text(
            MaterialLocalizations.of(context)
                .formatShortMonthDay(day)
                .replaceAll(RegExp(r'[\d\s.]'), ''),
            style: small,
          ),
        ],
      ),
    );
  }
}

/// The name of a voice channel, where people meet.
class VoicePlace extends StatelessWidget {
  const VoicePlace(
    this.session,
    this.channelId, {
    super.key,
    required this.style,
  });

  final Session session;
  final String? channelId;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final name = session.channelHere(channelId)?.name;
    if (name == null) return const SizedBox.shrink();
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        Icon(Icons.volume_up_outlined, size: 18, color: style.color),
        Flexible(
          child: Text(
            name,
            style: style,
            overflow: TextOverflow.ellipsis,
            semanticsLabel: 'in $name',
          ),
        ),
      ],
    );
  }
}

/// The name of the voice channel of an event.
class EventPlace extends StatelessWidget {
  const EventPlace(this.session, this.event, {super.key, required this.style});

  final Session session;
  final PlannedEvent event;
  final TextStyle style;

  @override
  Widget build(BuildContext context) =>
      VoicePlace(session, event.channelId, style: style);
}

/// Marks a planned stream among the other events.
class StreamMark extends StatelessWidget {
  const StreamMark({super.key});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        border: Border.all(color: palette.muted),
        borderRadius: palette.corners,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          Icon(liveIcon, size: 16, color: palette.muted),
          Flexible(
            child: Text(
              'Stream',
              style: TextStyle(fontSize: 14, color: palette.muted),
            ),
          ),
        ],
      ),
    );
  }
}

/// Says that an event was called off, and by whom.
class CalledOff extends StatelessWidget {
  const CalledOff(this.session, this.event, {super.key});

  final Session session;
  final PlannedEvent event;

  @override
  Widget build(BuildContext context) {
    final colour = context.palette.danger;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        Icon(Icons.block, size: 18, color: colour),
        Flexible(
          child: Text(
            calledOffText(session, event),
            style: TextStyle(
              fontSize: 15,
              color: colour,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ],
    );
  }
}

/// The first few of those who come.
class EventPeople extends StatelessWidget {
  const EventPeople(this.session, this.event, {super.key});

  final Session session;
  final PlannedEvent event;

  static const _most = 3;

  @override
  Widget build(BuildContext context) {
    final people = event.people;
    final style = TextStyle(fontSize: 15, color: context.palette.muted);
    final isStream = event.isStream;
    if (people.isEmpty) {
      return Text(peopleText(0, isStream: isStream), style: style);
    }
    final more = people.length - _most;
    final rest = [
      if (more > 0) 'and $more more',
      if (isStream) people.length == 1 ? 'wants to watch' : 'want to watch',
    ].join(' ');
    return Semantics(
      label: peopleText(people.length, isStream: isStream),
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          for (final id in people.take(_most))
            Tooltip(
              message: session.nameOf(id),
              child: PersonPicture(id: id, name: session.nameOf(id), size: 24),
            ),
          if (rest.isNotEmpty)
            Flexible(
              child: Padding(
                padding: const EdgeInsets.only(left: 4),
                child: Text(rest, style: style),
              ),
            ),
        ],
      ),
    );
  }
}

/// Does something with an event of [serverId], or says why it did not work out. Then what is
/// on screen may be out of date.
Future<void> tryWithEvent(
  BuildContext context,
  Session session,
  String serverId,
  Future<void> Function() action,
) => tryBelow(ScaffoldMessenger.of(context), session, serverId, action);

/// As [tryWithEvent], for what is no longer on screen by then.
Future<void> tryBelow(
  ScaffoldMessengerState messenger,
  Session session,
  String serverId,
  Future<void> Function() action,
) async {
  try {
    await action();
  } on ApiException catch (error) {
    if (messenger.mounted) {
      messenger.showSnackBar(SnackBar(content: Text(error.message)));
    }
    unawaited(session.events.load(serverId));
  }
}

/// Says yes to an event, and takes that back.
class ComingButton extends StatefulWidget {
  const ComingButton(this.session, this.event, {super.key});

  final Session session;
  final PlannedEvent event;

  @override
  State<ComingButton> createState() => _ComingButtonState();
}

class _ComingButtonState extends State<ComingButton> {
  bool _isBusy = false;

  Future<void> _answer() async {
    final session = widget.session;
    final serverId = session.serverId!;
    setState(() => _isBusy = true);
    await tryWithEvent(
      context,
      session,
      serverId,
      () => session.events.answer(
        serverId,
        widget.event.id,
        isComing: !widget.event.isComing,
      ),
    );
    if (mounted) setState(() => _isBusy = false);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final onPressed = _isBusy ? null : _answer;
    return widget.event.isComing
        ? FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: palette.line,
              foregroundColor: palette.text,
            ),
            onPressed: onPressed,
            icon: const Icon(Icons.check, size: 20),
            label: const Text(
              "You're coming",
              semanticsLabel: "You're coming. Press to take it back",
            ),
          )
        : FilledButton(onPressed: onPressed, child: const Text("I'm coming"));
  }
}

/// Turns the reminder of one event on or off.
class ReminderSwitch extends StatefulWidget {
  const ReminderSwitch({
    super.key,
    required this.session,
    required this.event,
    required this.isOn,
  });

  final Session session;
  final PlannedEvent event;
  final bool isOn;

  @override
  State<ReminderSwitch> createState() => _ReminderSwitchState();
}

class _ReminderSwitchState extends State<ReminderSwitch> {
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

/// Joins the call of an event that runs, and says who is there.
class JoinEvent extends StatelessWidget {
  const JoinEvent(this.session, this.event, {super.key, required this.onJoin});

  final Session session;
  final PlannedEvent event;
  final ValueChanged<Channel> onJoin;

  @override
  Widget build(BuildContext context) {
    final channel = session.channelHere(event.channelId);
    if (channel == null) return const SizedBox.shrink();
    final there = session.callers(channel.id).keys;
    final isThere = session.callChannel?.id == channel.id;
    final who = isThere
        ? 'You are there'
        : whoIsThere([for (final id in there) session.nameOf(id)]);
    return Wrap(
      spacing: 10,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (!isThere)
          FilledButton.icon(
            onPressed: session.canJoin(channel) ? () => onJoin(channel) : null,
            icon: const Icon(Icons.volume_up_outlined, size: 20),
            label: const Text('Join voice'),
          ),
        if (who != null) Muted(who),
      ],
    );
  }
}

/// What else someone who may change an event can do with it. Shows nothing for others.
class EventMenu extends StatelessWidget {
  const EventMenu(this.session, this.event, {super.key, this.isPost = false});

  final Session session;
  final PlannedEvent event;

  /// Whether it is on the card in a text channel.
  final bool isPost;

  Future<void> _callOff(BuildContext context) {
    final serverId = session.serverId!;
    final others = event.people.where((id) => id != session.account.id).length;
    final title = StreamerScope.safeText(context, event.title);
    return askFirst(
      context,
      session,
      title: 'Call off $title?',
      text: switch (others) {
        0 when event.isStream =>
          'Nobody has asked to be reminded, so nobody is told.',
        1 when event.isStream => 'The other person who wants to watch is told.',
        _ when event.isStream =>
          'The $others others who want to watch are told.',
        0 => 'Nobody else has said that they come, so nobody is told.',
        1 => 'The other person who comes is told.',
        _ => 'The $others others who come are told.',
      },
      action: 'Call it off',
      onAction: () => session.events.callOff(serverId, event.id),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mayChange = event.mayChange && !event.isCalledOff;
    final mayRemove = isPost && (event.post?.mayRemove ?? false);
    if (!mayChange && !mayRemove) return const SizedBox.shrink();
    final serverId = session.serverId!;
    return MenuAnchor(
      menuChildren: [
        if (mayChange)
          MenuRow(
            icon: Icons.edit_outlined,
            text: 'Change…',
            onPressed: () =>
                unawaited(showPlanWindow(context, session, before: event)),
          ),
        if (mayRemove)
          MenuRow(
            icon: Icons.close,
            text: 'Take it out of this channel',
            onPressed: () => unawaited(
              tryWithEvent(
                context,
                session,
                serverId,
                () => session.events.removePost(serverId, event.id),
              ),
            ),
          ),
        if (mayChange && mayRemove) const MenuLine(),
        if (mayChange)
          MenuRow(
            icon: Icons.event_busy_outlined,
            text: 'Call it off…',
            isHarmful: true,
            onPressed: () => unawaited(_callOff(context)),
          ),
      ],
      builder: (context, menu, _) => IconButton(
        tooltip: 'More',
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        icon: const Icon(Icons.more_horiz),
      ),
    );
  }
}
