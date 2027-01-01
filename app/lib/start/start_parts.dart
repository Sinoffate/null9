import 'package:material_ui/material_ui.dart';

import '../screens/parts.dart';
import '../theme/palette.dart';
import 'starter.dart';

/// Why Null9 did not start as the person chose, above the channels.
class StartNote extends StatelessWidget {
  const StartNote({super.key, required this.starter, required this.onChoose});

  final Starter starter;

  /// Opens the settings to choose another channel.
  final VoidCallback onChoose;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: starter,
    builder: (context, _) {
      final notice = starter.notice;
      if (notice == null) return const SizedBox.shrink();
      final StartNotice(:title, :text, :isProblem, :offersChoice) = notice;
      return Padding(
        padding: context.palette.notice,
        child: Note(
          icon: isProblem ? Icons.warning_amber_rounded : Icons.info_outline,
          title: '$title.',
          text: text,
          action: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [
              if (offersChoice)
                OutlinedButton(
                  onPressed: () {
                    starter.dismiss();
                    onChoose();
                  },
                  child: const Text('Choose'),
                ),
              IconButton(
                tooltip: 'Close this message',
                onPressed: starter.dismiss,
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// Says in the call panel why the person is in a call that they did not join just now.
class StartSign extends StatelessWidget {
  const StartSign({super.key});

  @override
  Widget build(BuildContext context) {
    final colour = context.palette.listText;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        Icon(Icons.info_outline, size: 16, color: colour),
        Flexible(
          child: Text(
            'Joined when Null9 started',
            style: TextStyle(fontSize: 14, color: colour),
          ),
        ),
      ],
    );
  }
}
