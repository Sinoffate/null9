import 'package:material_ui/material_ui.dart';

import '../big_screen/pick.dart';
import '../theme/palette.dart';
import 'cost_news.dart';
import 'cost_words.dart';

/// Says that someone asked this person to join a list of shared costs, until they answer.
class AskedCard extends StatelessWidget {
  const AskedCard({super.key, required this.news, required this.onOpen});

  final CostNews news;
  final void Function(AskedList ask) onOpen;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: news,
    builder: (context, _) {
      final ask = news.cards.lastOrNull;
      if (ask == null) return const SizedBox.shrink();
      final palette = context.palette;
      return Padding(
        padding: palette.notice,
        child: Semantics(
          container: true,
          liveRegion: true,
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: palette.panel,
              border: Border.all(color: palette.line),
              borderRadius: palette.corners,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 12,
              children: [
                const Icon(costIcon, size: 22),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 4,
                    children: [
                      Text(
                        '${ask.byName} asks you to join a list of shared costs',
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        '${listNameOf(context, ask.name)}, in '
                        '${ask.channelName} on ${ask.serverName}',
                        style: TextStyle(color: palette.muted),
                      ),
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          children: [
                            Careful(
                              child: OutlinedButton(
                                onPressed: news.later,
                                child: const Text('Later'),
                              ),
                            ),
                            FilledButton(
                              onPressed: () => onOpen(ask),
                              child: const Text('Look at it'),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
