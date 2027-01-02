import 'package:global_keys/global_keys.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../hotkeys/hotkey_choices.dart';
import '../hotkeys/hotkey_settings.dart';
import '../hotkeys/hotkeys.dart';
import '../permissions/parts.dart' show Muted;
import '../screens/call_places.dart';
import '../streamer_mode/streamer_mode.dart';
import 'counter_words.dart';
import 'counters_scope.dart';
import 'kept_counters.dart';

/// The counters that have a key on this device, by the names that may be on screen now.
/// Another account on this device may have some too, and its names stay with it.
List<CounterHotkey> counterKeys(BuildContext context, Hotkeys hotkeys) => [
  for (final use in hotkeys.choices.uses)
    if (use is CounterHotkey)
      switch (CountersScope.of(context)?.kept?.nameOf(use.counterId)) {
        final name? => CounterHotkey(
          use.counterId,
          use.step,
          name: StreamerScope.safeText(context, name),
        ),
        null => use,
      },
];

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
  if (kept.nameOf(counter.id) == null) {
    // Someone removed the counter while the window was open.
    await hotkeys.change(
      uses.fold(hotkeys.choices, (all, use) => all.having(use, null)),
    );
  } else if (!hotkeys.choices.hasKeyFor(counter.id)) {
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
