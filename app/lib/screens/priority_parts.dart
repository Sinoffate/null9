import 'package:material_ui/material_ui.dart';

import '../big_screen/pick.dart';
import '../state/priority_speakers.dart';
import '../state/settings.dart';
import '../theme/palette.dart';
import 'parts.dart';

/// A star and what it means. The words say it all, so the star is only for the eye.
class PrioritySign extends StatelessWidget {
  const PrioritySign(
    this.text, {
    super.key,
    required this.colour,
    this.fontSize = 14,
  });

  final String text;
  final Color colour;
  final double fontSize;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 6,
    children: [
      Icon(Icons.star_outline, size: fontSize + 2, color: colour),
      Flexible(
        child: Text(
          text,
          style: TextStyle(fontSize: fontSize, color: colour),
        ),
      ),
    ],
  );
}

/// Says once what a priority speaker is, when this person first meets one.
class PriorityNote extends StatelessWidget {
  const PriorityNote({
    super.key,
    required this.priority,
    required this.onSettings,
  });

  final PrioritySpeakers priority;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: priority,
    builder: (context, _) {
      final name = priority.toExplain;
      if (name == null) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.fromLTRB(28, 12, 28, 0),
        child: Note(
          icon: Icons.star_outline,
          isBelow: MediaQuery.sizeOf(context).width < 760,
          text:
              '$name is a priority speaker. While $name talks, the others are '
              'quieter for you.',
          action: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed: () {
                  priority.choices.learn();
                  onSettings();
                },
                child: const Text('Change how much'),
              ),
              Careful(
                child: OutlinedButton(
                  onPressed: priority.choices.learn,
                  child: const Text('OK'),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// How this person hears priority speakers.
class PrioritySettings extends StatelessWidget {
  const PrioritySettings({super.key, required this.settings});

  final Settings settings;

  @override
  Widget build(BuildContext context) {
    final choices = PriorityChoices(settings);
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        final text = Theme.of(context).textTheme;
        final percent = '${(choices.quieter * 100).round()}%';
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            Semantics(
              header: true,
              child: Text('What you hear', style: text.titleMedium),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Follow priority speakers'),
              subtitle: const Text(
                'If you turn this off, everyone keeps their normal volume.',
              ),
              value: choices.isFollowing,
              onChanged: (follow) => choices.isFollowing = follow,
            ),
            if (choices.isFollowing) ...[
              Text(
                'Quieter while a priority speaker talks: $percent',
                style: text.titleSmall,
              ),
              Slider(
                value: choices.quieter,
                divisions: 20,
                label: percent,
                semanticFormatterCallback: (value) =>
                    'Others ${(value * 100).round()} percent quieter while a '
                    'priority speaker talks',
                onChanged: (quieter) => choices.quieter = quieter,
              ),
              Text(
                'How much quieter everyone else gets. Their own volumes come '
                'back afterwards.',
                style: text.bodySmall,
              ),
            ],
            Text(
              'The server says who is a priority speaker. When they talk is '
              'noticed on this device only.',
              style: text.bodySmall?.copyWith(color: context.palette.muted),
            ),
          ],
        );
      },
    );
  }
}
