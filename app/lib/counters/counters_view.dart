import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../permissions/parts.dart' show Muted;
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'counter_row.dart';
import 'counter_windows.dart';
import 'counter_words.dart';
import 'counters_scope.dart';

/// All counters of a channel, and a way to add one.
class CountersView extends StatelessWidget {
  const CountersView({super.key, required this.session, required this.channel});

  final Session session;
  final Channel channel;

  void _add(BuildContext context) =>
      unawaited(showAddCounter(context, session, channel));

  @override
  Widget build(BuildContext context) => CountersUpToDate(
    session: session,
    channelId: channel.id,
    child: ListenableBuilder(
      listenable: Listenable.merge([session.counters, session]),
      builder: (context, _) => switch (session.counters.of(channel.id)) {
        null => Center(
          child: session.counters.hasFailed(channel.id)
              ? const Muted("The counters can't be loaded. Trying again…")
              : const CircularProgressIndicator(),
        ),
        [] => _empty(context),
        final counters => _list(context, counters),
      },
    ),
  );

  Widget _list(BuildContext context, List<Counter> counters) {
    final inset = context.palette.threadInset;
    final isFull = counters.length >= Counter.mostInChannel;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            padding: EdgeInsets.fromLTRB(inset, 10, inset, 16),
            children: [
              for (final counter in counters)
                Padding(
                  key: ValueKey(counter.id),
                  padding: const EdgeInsets.only(bottom: 10),
                  child: CounterRow(
                    session: session,
                    channel: channel,
                    counter: counter,
                  ),
                ),
              Muted(
                'Everyone who can write in ${channel.name} can count. The server '
                'keeps the name, the number and who changed it last.',
              ),
            ],
          ),
        ),
        if (mayCount(channel))
          Padding(
            padding: EdgeInsets.fromLTRB(inset, 0, inset, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: isFull ? null : () => _add(context),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('New counter'),
                ),
                if (isFull) const Muted(mostCountersText),
              ],
            ),
          ),
      ],
    );
  }

  Widget _empty(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        spacing: 12,
        children: [
          Icon(counterIcon, size: 28, color: context.palette.text),
          Text('Nothing is counted yet', style: windowTitle(context)),
          Text(
            mayCount(channel)
                ? 'Deaths, wins, or how often Dax gets lost.'
                : 'People who can write here can add a counter.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 15, color: context.palette.muted),
          ),
          if (mayCount(channel))
            FilledButton.icon(
              onPressed: () => _add(context),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('New counter'),
            ),
        ],
      ),
    ),
  );
}
