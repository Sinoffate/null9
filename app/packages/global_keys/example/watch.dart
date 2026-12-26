import 'dart:async';
import 'dart:io';

import 'package:global_keys/global_keys.dart';

/// Prints when a key is held, to try a desktop by hand:
///
///     dart run example/watch.dart f9
Future<void> main(List<String> arguments) async {
  final trigger = HoldTrigger.fromId(arguments.firstOrNull ?? 'f9');
  final system = KeySystem.current;
  final watcher = system.createWatcher(appId: 'io.github.sinoffate.null9');
  if (trigger == null || watcher == null) {
    stderr.writeln('No such key, or no way to watch one on ${system.name}.');
    exit(1);
  }
  void show(Object what) =>
      stdout.writeln('${DateTime.now().toIso8601String()} $what');
  watcher.changes.listen((held) => show(held ? 'held' : 'let go'));
  watcher.lost.listen((_) => show('stopped by the system'));
  final result = await watcher.start(trigger);
  show(switch (result) {
    Watching(:final chosenByDesktop) =>
      'watching ${trigger.label} on ${system.name} ${chosenByDesktop ?? ''}',
    NoKeyChosen() => 'the desktop has no key for this',
    Refused() => 'refused',
    CannotWatch(:final reason) => 'can not watch: ${reason.name}',
  });
  // The timers and the bus keep it running until Ctrl+C.
  await Completer<void>().future;
}
