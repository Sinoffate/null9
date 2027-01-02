import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import 'type_to_talk.dart';

/// Stands for a typed line, wherever people see that one is read out.
const readsOutIcon = Icons.chat_outlined;

/// Tells the person in their call panel that a line is read, while the box is closed.
class ReadingSign extends StatelessWidget {
  const ReadingSign({super.key, required this.talk});

  final TypeToTalk talk;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: talk,
    builder: (context, _) {
      final isReading = talk.reading != null;
      if (!isReading && !talk.wasStopped) return const SizedBox.shrink();
      final palette = context.palette;
      final colour = isReading ? palette.listText : palette.listMuted;
      return Row(
        spacing: 6,
        children: [
          Icon(readsOutIcon, size: 16, color: colour),
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(switch (talk.waiting.length) {
                _ when !isReading => 'Your line was stopped',
                0 => 'Reading',
                1 => 'Reading, 1 waits',
                final count => 'Reading, $count wait',
              }, style: TextStyle(fontSize: 14, color: colour)),
            ),
          ),
          if (isReading)
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: palette.listText,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                minimumSize: const Size(24, 24),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: talk.skip,
              child: const Text(
                'Stop',
                semanticsLabel: 'Stop this line',
                style: TextStyle(
                  fontSize: 14,
                  decoration: TextDecoration.underline,
                ),
              ),
            ),
        ],
      );
    },
  );
}
