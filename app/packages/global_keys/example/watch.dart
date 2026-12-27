import 'dart:async';
import 'dart:io';

import 'package:global_keys/global_keys.dart';

/// Prints when the talk key is held and when a hotkey is pressed, to try a desktop by hand:
///
///     dart run example/watch.dart f9 ctrl+shift+m alt+f10
Future<void> main(List<String> arguments) async {
  final key = HoldTrigger.fromId(arguments.firstOrNull ?? 'f9');
  final hotkeys = {for (final id in arguments.skip(1)) id: ?Hotkey.fromId(id)};
  final system = KeySystem.current;
  final watchers = system.createWatchers(
    appId: 'io.github.sinoffate.null9',
    nameOf: (id) => 'Hotkey $id',
  );
  if (key == null || watchers == null) {
    stderr.writeln('No such key, or no way to watch one on ${system.name}.');
    exit(1);
  }
  void show(Object what) =>
      stdout.writeln('${DateTime.now().toIso8601String()} $what');
  void tell(String name, StartResult result) => show(switch (result) {
    Watching(:final chosenByDesktop) =>
      'watching $name on ${system.name} ${chosenByDesktop ?? ''}',
    NoKeyChosen() => 'the desktop has no key for $name',
    Refused() => '$name refused',
    CannotWatch(:final reason) => 'can not watch $name: ${reason.name}',
  });
  watchers.talk.changes.listen((held) => show(held ? 'held' : 'let go'));
  watchers.talk.lost.listen((_) => show('talk key stopped by the system'));
  watchers.hotkeys.presses.listen((id) => show('pressed $id'));
  watchers.hotkeys.lost.listen((_) => show('hotkeys stopped by the system'));
  watchers.onChosen?.call(talkKey: key, held: const {}, hotkeys: hotkeys);
  await Future.wait([
    watchers.talk.start(key).then((result) => tell(key.label, result)),
    watchers.hotkeys.start(hotkeys).then((results) => results.forEach(tell)),
  ]);
  // The timers and the bus keep it running until Ctrl+C.
  await Completer<void>().future;
}
