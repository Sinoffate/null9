import 'package:flutter/widgets.dart';

import '../voice_input/voice_input.dart';
import 'voice_player.dart';

/// Lets everything below it record and play voice messages while it [isOn]. Otherwise they
/// show as the files that they are, and nobody can record.
class VoiceMessageScope extends InheritedWidget {
  const VoiceMessageScope({
    super.key,
    this.isOn = true,
    required this.voice,
    required this.player,
    required super.child,
  });

  final bool isOn;
  final VoiceInput voice;
  final VoicePlayer player;

  static VoiceMessageScope? of(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<VoiceMessageScope>();
    return scope?.isOn ?? false ? scope : null;
  }

  @override
  bool updateShouldNotify(VoiceMessageScope old) =>
      old.isOn != isOn || old.voice != voice || old.player != player;
}
