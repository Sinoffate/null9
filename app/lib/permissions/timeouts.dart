import 'package:material_ui/material_ui.dart';

import '../screens/parts.dart';
import '../state/session.dart';
import 'limit_fields.dart';
import 'limits.dart';
import 'models.dart';
import 'parts.dart';

/// "Today 14:20", or with a date for other days.
String momentText(BuildContext context, DateTime time) {
  final clock = TimeOfDay.fromDateTime(time).format(context);
  final now = DateTime.now();
  final days = DateTime(
    time.year,
    time.month,
    time.day,
  ).difference(DateTime(now.year, now.month, now.day)).inHours;
  // Hours, because a day can have 23 or 25 of them.
  return switch ((days / 24).round()) {
    0 => 'Today $clock',
    -1 => 'Yesterday $clock',
    1 => 'Tomorrow $clock',
    // The end of a ban can be years away.
    _ when time.year != now.year =>
      '${MaterialLocalizations.of(context).formatShortDate(time)} $clock',
    _ => '${MaterialLocalizations.of(context).formatMediumDate(time)} $clock',
  };
}

/// The same for when something ends, without "Today".
String endText(BuildContext context, DateTime until) =>
    DateUtils.isSameDay(until, DateTime.now())
    ? TimeOfDay.fromDateTime(until).format(context)
    : momentText(context, until);

/// Such as "1 hour" or "2 hours".
String unitText(int number, String unit) =>
    number == 1 ? '1 $unit' : '$number ${unit}s';

String minutesText(int minutes) {
  const hour = 60, day = 24 * hour;
  if (minutes % day == 0) return unitText(minutes ~/ day, 'day');
  if (minutes % hour == 0) return unitText(minutes ~/ hour, 'hour');
  return unitText(minutes, 'minute');
}

/// Such as "1 minute 30 seconds".
String secondsText(int seconds) => [
  if (seconds >= 3600) unitText(seconds ~/ 3600, 'hour'),
  if (seconds % 3600 >= 60) unitText(seconds % 3600 ~/ 60, 'minute'),
  if (seconds % 60 > 0) unitText(seconds % 60, 'second'),
].join(' ');

/// Takes the place of what someone who is timed out cannot use.
class TimeoutNote extends StatelessWidget {
  const TimeoutNote({super.key, required this.until});

  final DateTime until;

  @override
  Widget build(BuildContext context) {
    return Note(
      icon: Icons.schedule,
      text:
          'You are timed out until ${endText(context, until)}. You can read, but '
          'not write or join calls.',
    );
  }
}

/// Gives someone a timeout, or changes or ends the one they have.
Future<void> showTimeoutDialog(
  BuildContext context,
  Session session,
  String userId,
) => showDialog<void>(
  context: context,
  builder: (_) => _TimeoutDialog(session: session, userId: userId),
);

class _TimeoutDialog extends StatefulWidget {
  const _TimeoutDialog({required this.session, required this.userId});

  final Session session;
  final String userId;

  @override
  State<_TimeoutDialog> createState() => _TimeoutDialogState();
}

class _TimeoutDialogState extends State<_TimeoutDialog> {
  final _reason = TextEditingController();
  int _minutes = 10;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<List<Timeout>> _load() =>
      widget.session.api.permissions.timeouts(widget.session.serverId!);

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final server = session.server!;
    final name = session.nameOf(widget.userId);
    final most = server.limits?[RoleLimit.timeout.id];
    final choices = choicesUpTo(RoleLimit.timeout.choices, most);
    final minutes = closestTo(_minutes, choices);
    return ActionDialog(
      session: session,
      title: 'Time out $name',
      action: 'Time out',
      onAction: () async {
        await session.api.permissions.timeOut(
          server.id,
          widget.userId,
          minutes: minutes,
          reason: _reason.text.trim(),
        );
        await session.reload();
      },
      children: [
        Loaded(
          initial: const <Timeout>[],
          load: _load,
          version: null,
          builder: (context, timeouts, _) {
            final now = timeouts
                .where((timeout) => timeout.userId == widget.userId)
                .firstOrNull;
            if (now == null) return const SizedBox.shrink();
            return Note(
              icon: Icons.schedule,
              text:
                  '$name is timed out until '
                  '${momentText(context, now.until)}. Another timeout replaces '
                  'it.',
              action: OutlinedButton(
                onPressed: () async {
                  final navigator = Navigator.of(context);
                  final isDone = await attempt(
                    context,
                    session,
                    () => session.api.permissions.endTimeout(
                      server.id,
                      widget.userId,
                    ),
                  );
                  if (isDone) navigator.pop();
                },
                child: const Text('End it now'),
              ),
            );
          },
        ),
        Text(
          '$name can still read, but cannot write, share files or join calls, '
          'and is taken out of any call now.',
          style: const TextStyle(fontSize: 16),
        ),
        DropdownButtonFormField<int>(
          // What someone may choose can change while this is open.
          key: ValueKey(most),
          initialValue: minutes,
          decoration: const InputDecoration(labelText: 'For how long'),
          items: [
            for (final minutes in choices)
              DropdownMenuItem(
                value: minutes,
                child: Text(minutesText(minutes)),
              ),
          ],
          onChanged: (minutes) => setState(() => _minutes = minutes!),
        ),
        OwnLimitNote(RoleLimit.timeout, most),
        LabelledField(
          label: 'Reason, if you want to give one',
          controller: _reason,
        ),
        Muted(
          'The reason goes in the log. Leaving ${server.name} and coming back '
          'does not end a timeout. You can end it early from the same menu.',
        ),
      ],
    );
  }
}
