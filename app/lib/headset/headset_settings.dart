import 'package:material_ui/material_ui.dart';

import 'headset_buttons.dart';
import 'headset_choice.dart';

/// What the call button of a headset does, and trying what it sends.
class HeadsetSettings extends StatelessWidget {
  const HeadsetSettings({super.key, required this.buttons, this.onHotkeys});

  final HeadsetButtons buttons;

  /// Opens the hotkeys. Null where there are none.
  final VoidCallback? onHotkeys;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: buttons,
    builder: (context, _) {
      final text = Theme.of(context).textTheme;
      final choice = buttons.choice;
      final isInstead = buttons.system.playIsInstead;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Semantics(
            header: true,
            child: Text('Button on your headset', style: text.titleSmall),
          ),
          Text(
            'What the call button does during a call.',
            style: text.bodySmall,
          ),
          RadioGroup<HeadsetUse>(
            groupValue: choice.use,
            onChanged: (use) => buttons.change(
              HeadsetChoice(use: use!, usesPlay: choice.usesPlay),
            ),
            child: Column(
              children: [
                for (final use in HeadsetUse.values)
                  RadioListTile<HeadsetUse>(
                    contentPadding: EdgeInsets.zero,
                    value: use,
                    title: Text(use.title),
                  ),
              ],
            ),
          ),
          if (choice.use == HeadsetUse.mute)
            Text(
              'You always hear a sound: one for open, another for muted. A '
              'button can be pressed in a pocket.',
              style: text.bodySmall,
            ),
          if (choice.use != HeadsetUse.nothing)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                isInstead
                    ? 'Use the play button instead'
                    : 'Use the play button too',
              ),
              subtitle: const Text(
                'For headsets without a call button. During a call it no '
                'longer pauses your music.',
              ),
              value: choice.usesPlay,
              onChanged: (usesPlay) => buttons.change(
                HeadsetChoice(use: choice.use, usesPlay: usesPlay),
              ),
            ),
          _TryButton(buttons: buttons, onHotkeys: onHotkeys),
        ],
      );
    },
  );
}

class _TryButton extends StatelessWidget {
  const _TryButton({required this.buttons, required this.onHotkeys});

  final HeadsetButtons buttons;
  final VoidCallback? onHotkeys;

  @override
  Widget build(BuildContext context) {
    final choice = buttons.choice;
    final isPhone = buttons.system.playIsInstead;
    final again = OutlinedButton.icon(
      onPressed: buttons.tryButton,
      icon: const Icon(Icons.repeat, size: 18),
      label: const Text('Try again'),
    );
    final stop = OutlinedButton(
      onPressed: buttons.endTry,
      child: const Text('Stop'),
    );
    final done = FilledButton(
      onPressed: buttons.endTry,
      child: const Text('Done'),
    );
    return switch (buttons.tried) {
      HeadsetTry.no => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          OutlinedButton.icon(
            onPressed: buttons.tryButton,
            icon: const Icon(Icons.headphones, size: 18),
            label: const Text('Try the button'),
          ),
          Text(
            'Shows what your headset sends.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
      HeadsetTry.waiting => _Card(
        icon: Icons.headphones,
        title: 'Press the button on your headset',
        text: isPhone
            // Only one kind of button can arrive at a time.
            ? 'Press it every few seconds. You can turn the screen off to try '
                  'that too. Your microphone stays as it is.'
            : 'Null9 waits ${buttons.tryTime.inSeconds} seconds. Your '
                  'microphone stays as it is.',
        count: switch (buttons.secondsLeft) {
          final left when isPhone =>
            'Waiting for the ${buttons.triesPlay ? 'play' : 'call'} button. '
                '$left seconds left.',
          final left => '$left seconds left.',
        },
        actions: [stop],
      ),
      HeadsetTry.sentCall when isPhone && choice.usesPlay => _Card(
        icon: Icons.info_outline,
        title: 'Your headset sent the call button',
        text: 'Turn off the play button above, so that Null9 can use it.',
        actions: [done],
      ),
      HeadsetTry.sentCall => _Card(
        icon: Icons.check_circle_outline,
        title: 'That works',
        text: 'Your headset sent the call button. ${_does(choice.use)}',
        actions: [done],
      ),
      HeadsetTry.sentPlay when choice.usesPlay => _Card(
        icon: Icons.check_circle_outline,
        title: 'That works',
        text: 'Your headset sent the play button. ${_does(choice.use)}',
        actions: [done],
      ),
      HeadsetTry.sentPlay when choice.use == HeadsetUse.nothing => _Card(
        icon: Icons.info_outline,
        title: 'Your headset sent the play button',
        text:
            'Choose above what it does. Then Null9 can use the play button '
            'during calls.',
        actions: [done],
      ),
      HeadsetTry.sentPlay => _Card(
        icon: Icons.info_outline,
        title: 'Your headset sent the play button',
        text:
            'Null9 can use it during calls. Your music does not pause with it '
            'then.',
        actions: [
          OutlinedButton(
            onPressed: buttons.endTry,
            child: const Text('No, thanks'),
          ),
          FilledButton(
            onPressed: () => buttons
              ..change(HeadsetChoice(use: choice.use, usesPlay: true))
              ..endTry(),
            child: const Text('Use it'),
          ),
        ],
      ),
      HeadsetTry.nothing => _Card(
        icon: Icons.warning_amber,
        title: 'Nothing arrived',
        text: [
          'Some headsets keep the button to themselves, or another app uses '
              'it.',
          if (onHotkeys != null) 'A hotkey works with any keyboard.',
        ].join(' '),
        actions: [
          again,
          if (onHotkeys != null)
            OutlinedButton(
              onPressed: onHotkeys,
              child: const Text('Set a hotkey'),
            ),
        ],
      ),
    };
  }

  static String _does(HeadsetUse use) => switch (use) {
    HeadsetUse.nothing => 'Choose above what it does in a call.',
    HeadsetUse.mute => 'In a call it mutes and unmutes you.',
    HeadsetUse.leave => 'In a call it makes you leave.',
  };
}

class _Card extends StatelessWidget {
  const _Card({
    required this.icon,
    required this.title,
    required this.text,
    required this.actions,
    this.count,
  });

  final IconData icon;
  final String title;
  final String text;
  final List<Widget> actions;
  final String? count;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Semantics(
            liveRegion: true,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 12,
              children: [
                Icon(icon, size: 22),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 4,
                    children: [
                      Text(
                        title,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      Text(text),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // Not in the part above, or a screen reader would read each second out loud.
          if (count case final count?) Text(count),
          Wrap(spacing: 8, runSpacing: 8, children: actions),
        ],
      ),
    ),
  );
}
