import 'package:material_ui/material_ui.dart';

import '../screens/message_tile.dart' show timeOf;
import '../screens/parts.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'person_status.dart';

/// The icon of [availability] in a menu, and beside its name.
IconData availabilityIcon(Availability availability) => switch (availability) {
  Availability.online => Icons.check_circle_outline,
  Availability.away => Icons.bedtime_outlined,
  Availability.doNotDisturb => Icons.do_not_disturb_on_outlined,
};

/// A day only if it is not today, and the time.
String dayAndTime(
  BuildContext context,
  DateTime time, {
  required DateTime now,
}) {
  final clock = timeOf(context, time);
  bool isOn(DateTime day) => DateUtils.isSameDay(time, day);
  if (isOn(now)) return clock;
  if (isOn(DateTime(now.year, now.month, now.day + 1))) {
    return 'tomorrow, $clock';
  }
  final day = MaterialLocalizations.of(context).formatShortMonthDay(time);
  return '$day, $clock';
}

/// A name for screen readers, with the sign that they can't see.
String nameWithSign(String name, Availability availability) =>
    availability == Availability.online
    ? name
    : '$name, ${availability.title.toLowerCase()}';

/// The picture of a person, with a sign at its corner if they are away or do not want to be
/// disturbed. The words beside it have to say that too.
class WithStatusSign extends StatelessWidget {
  const WithStatusSign({
    super.key,
    required this.availability,
    required this.size,
    required this.back,
    required this.child,
  });

  final Availability availability;

  /// How wide the picture is.
  final double size;

  /// What the picture stands on. It shows around the sign, to tell the two apart.
  final Color back;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final (icon, colour) = switch (availability) {
      Availability.online => (null, null),
      Availability.away => (Icons.bedtime, palette.warning),
      Availability.doNotDisturb => (Icons.do_not_disturb_on, palette.danger),
    };
    final side = size * 0.46;
    // The picture stays the same widget, so that it does not load again.
    return Stack(
      clipBehavior: Clip.none,
      children: [
        child,
        if (icon != null)
          Positioned(
            right: -side * 0.25,
            bottom: -side * 0.25,
            child: ExcludeSemantics(
              child: Container(
                width: side,
                height: side,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: back, shape: BoxShape.circle),
                child: Icon(
                  icon,
                  size: side * 0.84,
                  color: Palette.signOn(back, colour!),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// The words of a status below a name.
class StatusLine extends StatelessWidget {
  const StatusLine(this.text, {super.key, required this.style});

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => Text(
    StreamerScope.safeText(context, text),
    style: style,
    maxLines: hasLargeText(context) ? 2 : 1,
    overflow: TextOverflow.ellipsis,
  );
}

/// The words of a status in a profile, and until when they hold.
class StatusPanel extends StatelessWidget {
  const StatusPanel({super.key, required this.status});

  final PersonStatus status;

  @override
  Widget build(BuildContext context) {
    final muted = context.palette.muted;
    return MergeSemantics(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Icon(Icons.chat_bubble_outline, color: muted),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Text(
                  StreamerScope.safeText(context, status.line),
                  style: const TextStyle(fontSize: 16),
                ),
                if (status.endsAt case final end?)
                  Text(
                    'Until ${dayAndTime(context, end, now: DateTime.now())}',
                    style: TextStyle(fontSize: 16, color: muted),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
