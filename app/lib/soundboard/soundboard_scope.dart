import 'package:material_ui/material_ui.dart';

import '../hotkeys/hotkey_choices.dart';
import '../hotkeys/hotkeys.dart';
import 'soundboard.dart';

/// Gives everything below it the person's sounds. There is none where Null9 can't play
/// sounds into a call.
class SoundboardScope extends InheritedNotifier<Soundboard> {
  const SoundboardScope({
    super.key,
    required Soundboard? board,
    this.hotkeys,
    required super.child,
  }) : super(notifier: board);

  /// Null where the app can't watch keys.
  final Hotkeys? hotkeys;

  static Soundboard? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SoundboardScope>()?.notifier;

  static Hotkeys? hotkeysOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SoundboardScope>()?.hotkeys;
}

/// What can have a key on [board].
List<SoundHotkey> hotkeysOn(Soundboard? board) => [
  for (final sound in board?.sounds ?? const [])
    SoundHotkey(sound.id, title: sound.name),
];

/// Beside someone whose soundboard plays. The words say it all, so the mark is only for
/// the eye.
class SoundSign extends StatelessWidget {
  const SoundSign(
    this.text, {
    super.key,
    required this.colour,
    this.fontSize = 14,
    this.icon = Icons.play_arrow_outlined,
  });

  final String text;
  final Color colour;
  final double fontSize;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 4,
    children: [
      Icon(icon, size: fontSize + 4, color: colour),
      Flexible(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 140),
          child: Text(
            text,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: fontSize, color: colour),
          ),
        ),
      ),
    ],
  );
}
