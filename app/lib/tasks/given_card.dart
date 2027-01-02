import 'package:material_ui/material_ui.dart';

import '../big_screen/pick.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'task_news.dart';
import 'task_words.dart';

/// Says that someone gave this person a task, until they answer.
class GivenCard extends StatelessWidget {
  const GivenCard({super.key, required this.news, required this.onOpen});

  final TaskNews news;
  final void Function(GivenTask task) onOpen;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: news,
    builder: (context, _) {
      final cards = news.cards;
      final task = cards.lastOrNull;
      if (task == null) return const SizedBox.shrink();
      final palette = context.palette;
      final more = cards.length - 1;
      final title = task.title.isEmpty
          ? null
          : StreamerScope.safeText(context, task.title);
      final due = task.due;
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
                const Icon(Icons.check_box_outlined, size: 22),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 4,
                    children: [
                      Text(
                        '${task.byName} gave you a task',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      if (title != null)
                        Text(
                          title,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                      Text(
                        [
                          if (due != null) dueText(due, DateTime.now()),
                          '${due == null ? 'In' : 'in'} ${task.channelName} on '
                              '${task.serverName}',
                        ].join(', '),
                        style: TextStyle(color: palette.muted),
                      ),
                      if (more > 0)
                        Text(
                          more == 1
                              ? 'You got one more.'
                              : 'You got $more more.',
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
                              onPressed: () {
                                news.opened(task.id);
                                onOpen(task);
                              },
                              child: const Text('Open'),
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
