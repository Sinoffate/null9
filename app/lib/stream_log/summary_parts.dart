import 'package:material_ui/material_ui.dart';

import '../screens/call_places.dart';
import '../theme/palette.dart';
import 'stream_log.dart';

/// Stands where the running stream was, until the person has looked or put it away.
class StreamEndedLine extends StatelessWidget {
  const StreamEndedLine({super.key, required this.log});

  final StreamLog log;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: log,
    builder: (context, _) {
      final news = log.news;
      if (news == null) return const SizedBox.shrink();
      final palette = context.palette;
      return Row(
        spacing: 10,
        children: [
          Icon(Icons.podcasts, size: 18, color: palette.muted),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  container: true,
                  liveRegion: true,
                  child: const Text(
                    'Your stream ended.',
                    style: TextStyle(fontSize: 15),
                  ),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                    padding: EdgeInsets.zero,
                    foregroundColor: palette.text,
                  ),
                  onPressed: () => CallPlaces.of(context).openSummary(news),
                  child: const Text(
                    'See how it went',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.normal,
                      decoration: TextDecoration.underline,
                    ),
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Put this away',
            onPressed: log.dismiss,
            icon: const Icon(Icons.close, size: 20),
          ),
        ],
      );
    },
  );
}

/// Opens how the stream with the id [streamId] went. Nothing if this device doesn't know.
class HowItWentButton extends StatelessWidget {
  const HowItWentButton({
    super.key,
    required this.log,
    required this.streamId,
    required this.title,
  });

  final StreamLog? log;
  final String streamId;

  /// What the stream is called, for a screen reader.
  final String title;

  @override
  Widget build(BuildContext context) {
    final log = this.log;
    if (log == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: log,
      builder: (context, _) => switch (log.find(streamId)) {
        final summary? => OutlinedButton(
          onPressed: () => CallPlaces.of(context).openSummary(summary),
          child: Text('See how it went', semanticsLabel: 'See how $title went'),
        ),
        null => const SizedBox.shrink(),
      },
    );
  }
}
