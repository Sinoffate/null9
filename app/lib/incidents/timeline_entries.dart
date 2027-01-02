import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../screens/menu_parts.dart';
import '../screens/message_tile.dart' show timeOf;
import '../screens/parts.dart' show dayInWords;
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'entry_window.dart';
import 'incident.dart';
import 'incident_words.dart';

/// Says at the bottom of the screen what went wrong.
void tellProblem(ScaffoldMessengerState messenger, String text) => messenger
  ..clearSnackBars()
  ..showSnackBar(SnackBar(content: Text(text)));

/// What happened, in order. Whoever added an entry can correct it or take it out.
class TimelineEntries extends StatelessWidget {
  const TimelineEntries({
    super.key,
    required this.session,
    required this.channel,
    required this.timeline,
    this.onOpenMessage,
  });

  final Session session;
  final Channel channel;
  final IncidentTimeline timeline;

  /// Leads to the message of an entry. Null where there is no way to it.
  final void Function(Message message)? onOpenMessage;

  @override
  Widget build(BuildContext context) {
    final entries = timeline.entries;
    final now = DateTime.now();
    final muted = TextStyle(fontSize: 14, color: context.palette.muted);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (at, entry) in entries.indexed) ...[
          // Without one, it all happened today.
          if (at == 0
              ? !isSameDay(entry.at, now)
              : !isSameDay(entry.at, entries[at - 1].at))
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 4),
              child: Semantics(
                header: true,
                child: Text(
                  isSameDay(entry.at, now)
                      ? 'Today'
                      : dayInWords(
                          entry.at,
                          withYear: entry.at.year != now.year,
                        ),
                  style: muted,
                ),
              ),
            ),
          _Entry(
            key: ValueKey(entry.id),
            session: session,
            channel: channel,
            incident: timeline.incident,
            entry: entry,
            place: '${at + 1} of ${entries.length}',
            onOpenMessage: onOpenMessage,
          ),
        ],
      ],
    );
  }
}

class _Entry extends StatelessWidget {
  const _Entry({
    super.key,
    required this.session,
    required this.channel,
    required this.incident,
    required this.entry,
    required this.place,
    required this.onOpenMessage,
  });

  final Session session;
  final Channel channel;
  final Incident incident;
  final TimelineEntry entry;

  /// For a screen reader, which can't see how long the list is.
  final String place;
  final void Function(Message message)? onOpenMessage;

  static const _icons = {
    EntryKind.opened: Icons.warning_amber_rounded,
    EntryKind.takenOver: Icons.people_outline,
    EntryKind.ended: Icons.check,
    EntryKind.openedAgain: Icons.warning_amber_rounded,
    EntryKind.message: Icons.chat_bubble_outline,
    EntryKind.words: Icons.edit_outlined,
  };

  Future<void> _takeOut(ScaffoldMessengerState messenger) async {
    try {
      await session.incidents.removeEntry(incident.id, entry.id);
    } on ApiException catch (error) {
      tellProblem(messenger, error.message);
    }
  }

  List<Widget> _menu(BuildContext context) {
    final isOwn = entry.addedBy == session.account.id;
    final isAdded = entry.kind?.isAdded ?? false;
    final message = entry.message;
    final open = onOpenMessage;
    return [
      if (isOwn &&
          entry.kind == EntryKind.words &&
          !isGone(entry) &&
          !incident.isOver &&
          channel.may('send_messages'))
        MenuRow(
          icon: Icons.edit_outlined,
          text: 'Correct it',
          onPressed: () =>
              unawaited(correctEntry(context, session, incident, entry)),
        ),
      if (message != null && !message.isDeleted && open != null)
        MenuRow(
          icon: Icons.chat_bubble_outline,
          text: 'Show in chat',
          onPressed: () => open(message),
        ),
      if (isAdded && (isOwn || channel.may('manage_messages')))
        MenuRow(
          icon: Icons.playlist_remove,
          text: 'Take it out',
          onPressed: () => unawaited(_takeOut(ScaffoldMessenger.of(context))),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final muted = context.palette.muted;
    final time = timeOf(context, entry.at);
    final text = StreamerScope.safeText(
      context,
      entryText(entry, line: channel.topic, nameOf: session.nameOf),
    );
    final source = entrySource(entry);
    final isPlaceOnly = isGone(entry);
    final menu = _menu(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Semantics(
              container: true,
              label: [
                time,
                text,
                if (source != null)
                  entry.kind == EntryKind.message
                      ? '${source[0].toLowerCase()}${source.substring(1)}'
                      : source,
                place,
              ].join(', '),
              excludeSemantics: true,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 10,
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(minWidth: 42),
                      child: Text(
                        time,
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.5,
                          color: muted,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Icon(
                        _icons[entry.kind] ?? Icons.help_outline,
                        size: 17,
                        color: muted,
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 3,
                        children: [
                          Text(
                            text,
                            maxLines: 6,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              color: isPlaceOnly ? muted : null,
                              fontStyle: isPlaceOnly ? FontStyle.italic : null,
                            ),
                          ),
                          if (source != null)
                            Text(
                              source,
                              style: TextStyle(fontSize: 14, color: muted),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (menu.isNotEmpty)
            MenuAnchor(
              menuChildren: menu,
              builder: (context, menu, _) => IconButton(
                tooltip: 'Options of this entry',
                color: muted,
                icon: const Icon(Icons.more_horiz),
                onPressed: () => menu.isOpen ? menu.close() : menu.open(),
              ),
            ),
        ],
      ),
    );
  }
}
