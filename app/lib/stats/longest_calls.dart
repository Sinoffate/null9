import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../profiles/person_picture.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'models.dart';
import 'stats_parts.dart';

/// Such as "6 h 12 min".
String _length(int minutes) => [
  if (minutes >= 60) '${minutes ~/ 60} h',
  if (minutes % 60 > 0 || minutes == 0) '${minutes % 60} min',
].join(' ');

String _name(Session session, String id) => id == session.account.id
    ? '${session.nameOf(id)} (you)'
    : session.nameOf(id);

/// The longest calls with those who joined in. A press names them.
class LongestCalls extends StatelessWidget {
  const LongestCalls({super.key, required this.session, required this.calls});

  final Session session;
  final List<LongCall> calls;

  @override
  Widget build(BuildContext context) => StatsCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const StatsHeading('Longest calls', detail: 'In the last year'),
        for (final (index, call) in calls.indexed) ...[
          if (index > 0) const Divider(height: 1),
          _CallRow(session: session, call: call),
        ],
      ],
    ),
  );
}

class _CallRow extends StatelessWidget {
  const _CallRow({required this.session, required this.call});

  /// How many pictures there are at most.
  static const _shown = 4;

  final Session session;
  final LongCall call;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final muted = TextStyle(fontSize: 14, color: palette.muted);
    final more = call.people.length - _shown;
    return Semantics(
      container: true,
      button: true,
      label:
          '${_length(call.minutes)}, ${monthInWords(call.month)}, '
          '${call.people.length} people',
      excludeSemantics: true,
      onTap: () => _open(context),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: () => _open(context),
          borderRadius: palette.corners,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              spacing: 12,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _length(call.minutes),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(monthInWords(call.month), style: muted),
                    ],
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 4,
                  children: [
                    for (final id in call.people.take(_shown))
                      PersonPicture(id: id, name: session.nameOf(id), size: 24),
                    if (more > 0) Text('+$more', style: muted),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _open(BuildContext context) => unawaited(
    showDialog<void>(
      context: context,
      builder: (_) => _CallWindow(session: session, call: call),
    ),
  );
}

class _CallWindow extends StatelessWidget {
  const _CallWindow({required this.session, required this.call});

  final Session session;
  final LongCall call;

  @override
  Widget build(BuildContext context) {
    final channel = session.loadedChannel(call.channelId)?.name;
    final month = monthInWords(call.month);
    return AlertDialog(
      scrollable: true,
      title: Text(_length(call.minutes), style: windowTitle(context)),
      content: SizedBox(
        width: 360,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Text(
              channel == null ? month : '$month, in $channel',
              style: TextStyle(fontSize: 15, color: context.palette.muted),
            ),
            for (final id in call.people)
              Row(
                spacing: 10,
                children: [
                  PersonPicture(id: id, name: session.nameOf(id), size: 28),
                  Expanded(
                    child: Text(
                      _name(session, id),
                      style: const TextStyle(fontSize: 16),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
