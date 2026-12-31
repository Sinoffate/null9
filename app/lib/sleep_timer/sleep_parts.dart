import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';

import '../screens/join_call.dart';
import '../screens/message_tile.dart' show timeOf;
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'sleep_timer.dart';
import 'sleep_window.dart';

const sleepIcon = Icons.snooze;

/// Says in the call panel when the person leaves, or what became of the timer.
class SleepSign extends StatelessWidget {
  const SleepSign({super.key, required this.timer});

  final SleepTimer timer;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: timer,
    builder: (context, _) {
      final palette = context.palette;
      final plan = timer.plan;
      final (words, button) = switch ((plan, timer.note)) {
        (final plan?, _) => (
          plan.kind == SleepKind.quiet
              ? 'Leaving if quiet, ${timer.minutesLeft} min'
              : 'Leaving at ${timeOf(context, timer.endsAt!)}',
          (
            text: 'Change',
            label: 'Change the sleep timer',
            onTap: () => unawaited(showSleepWindow(context, timer)),
          ),
        ),
        (_, SleepNote.stayed) => ('You stay. The timer is off', null),
        (_, SleepNote.off) => (
          'The sleep timer is off',
          (
            text: 'Set it again',
            label: 'Set the sleep timer again',
            onTap: timer.setAgain,
          ),
        ),
        _ => (null, null),
      };
      if (words == null) return const SizedBox.shrink();
      final style = TextStyle(fontSize: 14, color: palette.listText);
      final isLarge = hasLargeText(context);
      final change = button == null
          ? null
          : TextButton(
              style: TextButton.styleFrom(
                foregroundColor: palette.listText,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                minimumSize: const Size(48, 32),
              ),
              onPressed: button.onTap,
              child: Text(
                button.text,
                semanticsLabel: button.label,
                style: const TextStyle(
                  fontSize: 14,
                  decoration: TextDecoration.underline,
                ),
              ),
            );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            spacing: 6,
            children: [
              Icon(sleepIcon, size: 16, color: palette.listText),
              Expanded(child: Text(words, style: style)),
              if (!isLarge) ?change,
            ],
          ),
          // Beside it, large words would get one to a line.
          if (isLarge) ?change,
          if (plan != null && timer.endsOwnShare)
            Text('Your share ends then too', style: style),
        ],
      );
    },
  );
}

/// The last minute before the timer leaves, and afterwards what it did. It has no height
/// while there is neither, and never takes the focus.
class SleepNews extends StatelessWidget {
  const SleepNews({
    super.key,
    required this.timer,
    required this.session,
    this.padding = EdgeInsets.zero,
  });

  final SleepTimer timer;
  final Session session;
  final EdgeInsets padding;

  /// Two fit beside each other in the narrow panel of a computer.
  static const _tight = ButtonStyle(
    padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 8)),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([timer, session]),
    builder: (context, _) {
      if (timer.secondsLeft case final seconds?) {
        final time = seconds == 1 ? '1 second' : '$seconds seconds';
        return _box(
          context,
          title: 'Leaving in $time',
          text: 'Your sleep timer ends.',
          // Reading out every second would talk over the call.
          label: 'Leaving in one minute. Press Stay to stay in the call.',
          buttons: [
            OutlinedButton(
              style: _tight,
              onPressed: timer.leaveNow,
              child: const Text('Leave now'),
            ),
            FilledButton(
              style: _tight,
              onPressed: timer.stay,
              child: const Text('Stay'),
            ),
          ],
        );
      }
      final left = timer.left;
      if (left == null) return const SizedBox.shrink();
      final device = defaultTargetPlatform == TargetPlatform.android
          ? 'phone'
          : 'computer';
      final channel = session.loadedChannel(left.channel.id);
      return _box(
        context,
        title:
            'You left ${left.channel.name} '
            '${left.whileAsleep ? 'just now' : 'at ${timeOf(context, left.at)}'}',
        text: left.whileAsleep
            ? 'Your sleep timer ended while this $device slept.'
            : 'Your sleep timer ended.',
        buttons: [
          OutlinedButton(
            style: _tight,
            onPressed: timer.dismissLeft,
            child: const Text('Close'),
          ),
          if (channel != null && session.canJoin(channel))
            FilledButton(
              style: _tight,
              onPressed: () => unawaited(joinCall(context, session, channel)),
              child: const Text('Join again'),
            ),
        ],
      );
    },
  );

  Widget _box(
    BuildContext context, {
    required String title,
    required String text,
    required List<Widget> buttons,
    String? label,
  }) {
    final palette = context.palette;
    return Padding(
      padding: padding,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: palette.main,
          border: Border.all(color: palette.line),
          borderRadius: palette.corners,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            Semantics(
              container: true,
              liveRegion: true,
              label: label,
              excludeSemantics: label != null,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: palette.text,
                    ),
                  ),
                  Text(
                    text,
                    style: TextStyle(fontSize: 14, color: palette.muted),
                  ),
                ],
              ),
            ),
            if (hasLargeText(context))
              ...buttons
            else
              Row(
                spacing: 8,
                children: [
                  for (final button in buttons) Expanded(child: button),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
