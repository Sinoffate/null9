import 'package:global_keys/global_keys.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../hotkeys/hotkey_choices.dart';
import '../hotkeys/hotkey_settings.dart';
import '../hotkeys/hotkeys.dart';
import '../permissions/parts.dart' show Muted;
import '../screens/call_places.dart';
import 'counter_words.dart';
import 'kept_counters.dart';

/// Has the person choose keys that count [counter], for this device.
Future<void> showCounterHotkeys(
  BuildContext context, {
  required Hotkeys hotkeys,
  required KeptCounters kept,
  required Channel channel,
  required Counter counter,
}) async {
  final uses = [
    for (final step in const [CounterStep.more, CounterStep.less])
      CounterHotkey(counter.id, step, name: counterName(context, counter)),
  ];
  // Before the first key, because the desktop may ask about it by name.
  kept.keepName(channel.id, counter);
  await showCallWindow<void>(
    context,
    _HotkeysWindow(hotkeys: hotkeys, counter: counter, uses: uses),
  );
  if (uses.every((use) => hotkeys.choices[use] == null)) {
    kept.dropName(counter.id);
  }
}

class _HotkeysWindow extends StatelessWidget {
  const _HotkeysWindow({
    required this.hotkeys,
    required this.counter,
    required this.uses,
  });

  final Hotkeys hotkeys;
  final Counter counter;
  final List<CounterHotkey> uses;

  @override
  Widget build(BuildContext context) => CallWindow(
    title: 'Hotkeys for ${counterName(context, counter)}',
    width: 480,
    actions: [
      FilledButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Done'),
      ),
    ],
    children: [
      const Muted(
        'They count while a game is in front. A short sound tells you that it '
        "worked. Others don't hear it.",
      ),
      for (final use in uses)
        HotkeySettings(
          key: ValueKey(use.id),
          hotkeys: hotkeys,
          system: KeySystem.current,
          only: use,
          onlyTitle: use.step == CounterStep.more ? 'Add one' : 'Take one away',
        ),
      ListenableBuilder(
        listenable: hotkeys,
        builder: (context, _) => hotkeys.restsOutsideCalls
            ? const Row(
                spacing: 12,
                children: [
                  Icon(Icons.info_outline, size: 18),
                  Expanded(
                    child: Text(
                      'On this desktop they work only during a call.',
                    ),
                  ),
                ],
              )
            : const SizedBox.shrink(),
      ),
    ],
  );
}
