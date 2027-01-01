import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../call/call_details.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'detail_parts.dart';

/// How the connection of someone else in a call does, for the owner and administrators.

/// Others get whole percents only.
String _percent(double part) => '${(part * 100).round()}%';

/// Such as `40 ms, 1% loss`, with the direction that loses more. Empty while nothing is
/// known.
String connectionInWords(CallDetails details) {
  final losses = [?details.sent.lost, ?details.received.lost];
  return [
    if (details.ping case final ping?) timeInWords(ping),
    if (losses.isNotEmpty) '${_percent(losses.reduce(max))} loss',
  ].join(', ');
}

/// Below someone's name in a call. Shows nothing to people who may not know.
class ConnectionLine extends StatelessWidget {
  const ConnectionLine({
    super.key,
    required this.session,
    required this.channelId,
    required this.userId,
    this.isCentered = false,
  });

  final Session session;
  final String channelId;
  final String userId;
  final bool isCentered;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session.connections,
    builder: (context, _) {
      final details = session.connectionOf(channelId, userId);
      final words = details == null ? '' : connectionInWords(details);
      if (words.isEmpty) return const SizedBox.shrink();
      final palette = context.palette;
      final hasProblem = details!.problem != null;
      final colour = hasProblem ? palette.trouble : palette.muted;
      return Semantics(
        label: hasProblem ? 'Bad connection, $words' : 'Connection, $words',
        excludeSemantics: true,
        child: Row(
          mainAxisAlignment: isCentered
              ? MainAxisAlignment.center
              : MainAxisAlignment.start,
          spacing: 5,
          children: [
            Icon(
              hasProblem
                  ? Icons.signal_cellular_connected_no_internet_0_bar
                  : Icons.signal_cellular_alt,
              size: 15,
              color: colour,
            ),
            Flexible(
              child: Text(
                words,
                style: TextStyle(
                  fontSize: 14,
                  color: colour,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}

/// Every number, as a part of the menu about someone in a call.
class PersonConnection extends StatelessWidget {
  const PersonConnection({
    super.key,
    required this.session,
    required this.channelId,
    required this.userId,
  });

  final Session session;
  final String channelId;
  final String userId;

  static String _lost(VoiceWay way) => switch (way.lost) {
    final lost? => _percent(lost),
    null => 'No sound lately',
  };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session.connections,
    builder: (context, _) {
      final details = session.connectionOf(channelId, userId);
      return Padding(
        padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
        child: SizedBox(
          width: 240,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (details == null)
                const DetailWords('Their app says nothing about its connection')
              else
                for (final (name, value) in [
                  (
                    'Ping',
                    switch (details.ping) {
                      final ping? => timeInWords(ping),
                      null => 'Measuring',
                    },
                  ),
                  ('Packet loss, sending', _lost(details.sent)),
                  ('Packet loss, receiving', _lost(details.received)),
                ])
                  DetailRow(name: name, value: value),
            ],
          ),
        ),
      );
    },
  );
}
