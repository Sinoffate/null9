import 'package:material_ui/material_ui.dart';

import '../permissions/timeouts.dart' show minutesText;
import '../screens/call_errors.dart';
import '../screens/call_places.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'away_watch.dart';

/// Asks whether the person is still there, until they are or are moved.
Future<void> showAwayQuestion(BuildContext context, AwayWatch watch) async {
  await showCallWindow(context, _AwayQuestion(watch));
  // Closing it is an answer too. After a move there is no question left.
  if (watch.secondsLeft != null) watch.iAmHere();
}

class _AwayQuestion extends StatefulWidget {
  const _AwayQuestion(this.watch);

  final AwayWatch watch;

  @override
  State<_AwayQuestion> createState() => _AwayQuestionState();
}

class _AwayQuestionState extends State<_AwayQuestion> {
  // What it said last stays while it closes.
  late var _plan = widget.watch.plan;
  late var _seconds = widget.watch.secondsLeft ?? 0;

  @override
  void initState() {
    super.initState();
    widget.watch.addListener(_onChange);
    // It may be over by the time that a minimized window or a dark screen draws this.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _onChange();
    });
  }

  @override
  void dispose() {
    widget.watch.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    final seconds = widget.watch.secondsLeft;
    if (seconds == null) {
      // Another window can be on top of this one.
      if (ModalRoute.of(context) case final route? when route.isActive) {
        Navigator.of(context).removeRoute(route);
      }
      return;
    }
    setState(() {
      _seconds = seconds;
      _plan = widget.watch.plan ?? _plan;
    });
  }

  @override
  Widget build(BuildContext context) {
    final channel = _plan?.to.name ?? '';
    final quiet = minutesText(_plan?.minutes ?? 0);
    final time = _seconds == 1 ? '1 second' : '$_seconds seconds';
    return CallWindow(
      title: 'Are you still there?',
      actions: [
        FilledButton(
          onPressed: widget.watch.iAmHere,
          child: const Text("I'm here"),
        ),
      ],
      children: [
        Semantics(
          liveRegion: true,
          // Reading out every second would talk over the call.
          label:
              'You will be moved to $channel in less than a minute, because '
              'you have been quiet for $quiet. You will arrive muted.',
          excludeSemantics: true,
          child: MixedText([
            'You will be moved to ',
            Strong(channel),
            ' in ',
            Strong(time),
            ', because you have been quiet for $quiet. You will arrive muted.',
          ], style: const TextStyle(fontSize: 16, height: 1.5)),
        ),
        Text(
          widget.watch.maySpeak
              ? 'Speak, click or press any key to stay.'
              : 'Click or press any key to stay.',
          style: TextStyle(fontSize: 15, color: context.palette.muted),
        ),
      ],
    );
  }
}

/// Says why this device is in the away channel, and offers the way back.
class MovedAwayNote extends StatelessWidget {
  const MovedAwayNote({super.key, required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) {
    final moved = session.movedAway;
    if (moved == null) return const SizedBox.shrink();
    final back = session.wayBack;
    final isNarrow = MediaQuery.sizeOf(context).width < phoneWidth;
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 12, 28, 0),
      child: CallMessage(
        icon: Icons.bedtime_outlined,
        title: 'You were moved to ${moved.to.name}',
        text:
            'You had been quiet for ${minutesText(moved.minutes)}. You arrived '
            'muted, so nobody here heard you.',
        action: Flex(
          direction: isNarrow || hasLargeText(context)
              ? Axis.vertical
              : Axis.horizontal,
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: isNarrow
              ? CrossAxisAlignment.stretch
              : CrossAxisAlignment.end,
          spacing: 10,
          children: [
            if (back != null)
              FilledButton(
                onPressed: session.leaveAway,
                child: Text('Go back to ${back.name}'),
              ),
            OutlinedButton(
              onPressed: session.stayAway,
              child: const Text('Stay here'),
            ),
          ],
        ),
      ),
    );
  }
}
