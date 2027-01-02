import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../events/event_clock.dart';
import '../message_body/message_body.dart';
import '../permissions/parts.dart';
import '../profiles/person_picture.dart';
import '../screens/call_places.dart';
import '../screens/message_tile.dart' show emojiOfMessage;
import '../state/session.dart';
import '../theme/palette.dart';
import 'free_times.dart';
import 'free_window.dart';
import 'free_words.dart';

/// A message that asks when people are free.
class FreeView extends StatelessWidget {
  const FreeView({
    super.key,
    required this.session,
    required this.message,
    required this.times,
  });

  final Session session;
  final Message message;

  /// Those in [message].
  final FreeTimes times;

  static const _most = 6;

  void _open(BuildContext context, {required bool showsEveryone}) => unawaited(
    showFreeTimes(context, session, message, showsEveryone: showsEveryone),
  );

  /// The buttons, the one to press first.
  List<Widget> _buttons(BuildContext context, {required bool isOver}) {
    void mark() => _open(context, showsEveryone: false);
    void show() => _open(context, showsEveryone: true);
    final event = times.event;
    final mayOpenEvent =
        event != null &&
        session.events.find(session.serverId, event.id) != null;
    return [
      if (mayOpenEvent)
        OutlinedButton(
          onPressed: () => CallPlaces.of(context).openEvent(event.id),
          child: const Text('Show the event'),
        ),
      if (isOver || event != null)
        OutlinedButton(onPressed: show, child: const Text('Show everyone'))
      else if (times.isMine) ...[
        OutlinedButton.icon(
          onPressed: mark,
          icon: const Icon(Icons.edit_outlined, size: 18),
          label: const Text('Change your times'),
        ),
        FilledButton(onPressed: show, child: const Text('Show everyone')),
      ] else ...[
        FilledButton.icon(
          onPressed: mark,
          icon: const Icon(Icons.edit_outlined, size: 18),
          label: const Text('Mark your times'),
        ),
        OutlinedButton(onPressed: show, child: const Text('Show everyone')),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) => EventClock(
    events: session.events,
    builder: (context, now) {
      final palette = context.palette;
      final isOver = times.isOver(now);
      final asked = askedText(context, times.days);
      final channel = session.channelHere(message.channelId)?.name;
      return Semantics(
        container: true,
        explicitChildNodes: true,
        child: Container(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.textScalerOf(context).scale(16) * 32.5,
          ),
          margin: const EdgeInsets.only(top: 2),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            border: Border.all(color: palette.line),
            borderRadius: palette.corners,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              FreeName(session: session, message: message, isBold: true),
              if (times.areAnswersDeleted)
                Text(
                  'This was for ${daysText(times.days)}. The answers are '
                  'deleted.',
                )
              else ...[
                Text(asked, style: const TextStyle(fontSize: 15)),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final person in times.people.take(_most))
                      Tooltip(
                        message: person.name,
                        excludeFromSemantics: true,
                        child: PersonPicture(
                          id: person.id,
                          name: person.name,
                          size: 24,
                          takesFocus: false,
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: Muted(answeredText(times), size: 15),
                    ),
                  ],
                ),
                if (times.event case final event?)
                  Row(
                    spacing: 6,
                    children: [
                      const Icon(Icons.event_outlined, size: 18),
                      Expanded(
                        child: Text(
                          '${dayText(event.startsAt)}, '
                          '${clockText(context, event.startsAt)}',
                          semanticsLabel:
                              'Planned for ${dayText(event.startsAt)}, '
                              '${clockText(context, event.startsAt)}',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: _buttons(context, isOver: isOver),
                ),
                if (!times.isMine && !isOver)
                  Muted(
                    'Everyone who can see ${channel ?? 'this channel'} sees who '
                    'is free when.',
                  ),
              ],
            ],
          ),
        ),
      );
    },
  );
}

/// What the question is for, also in a list of messages, where nobody answers.
class FreeName extends StatelessWidget {
  const FreeName({
    super.key,
    required this.session,
    required this.message,
    this.isBold = false,
  });

  final Session session;
  final Message message;
  final bool isBold;

  @override
  Widget build(BuildContext context) {
    final muted = context.palette.muted;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Row(
          spacing: 6,
          children: [
            Icon(freeIcon, size: 16, color: muted),
            Expanded(
              child: Text(
                'When are you free?',
                style: TextStyle(fontSize: 14, color: muted),
              ),
            ),
          ],
        ),
        DefaultTextStyle.merge(
          style: TextStyle(fontWeight: isBold ? FontWeight.bold : null),
          child: MessageBody(
            text: message.words,
            mentionName: session.nameOf,
            emoji: emojiOfMessage(session, message),
            hasMoments: session.triesLater,
            hasSpoilers: session.triesLater,
          ),
        ),
      ],
    );
  }
}

/// Deletes the person's own answer.
Future<void> takeFreeTimesBack(
  BuildContext context,
  Session session,
  Message message,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final own = session.ownTimes.open(message.id);
  try {
    await own.load();
    final isDone = own.times != null && await own.takeBack();
    if (!messenger.mounted) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          isDone
              ? 'Your times are deleted.'
              : own.saveProblem ??
                    own.problem ??
                    'Your times could not be deleted.',
        ),
      ),
    );
  } finally {
    session.ownTimes.close(own);
  }
}
