import 'package:flutter/foundation.dart';

import '../state/settings.dart';

/// What the call button of a headset does during a call.
enum HeadsetUse {
  /// Chosen at first, so that no headset can open a microphone before its owner wants that.
  nothing('Nothing in Null9'),
  mute('Mute and unmute'),
  leave('Leave the call');

  const HeadsetUse(this.title);

  final String title;
}

/// What a person chose for the button on their headset. It stays on this device.
@immutable
class HeadsetChoice {
  const HeadsetChoice({this.use = HeadsetUse.nothing, this.usesPlay = false});

  factory HeadsetChoice.load(Settings settings) => HeadsetChoice(
    use:
        HeadsetUse.values.asNameMap()[settings.choice<String>(_use)] ??
        HeadsetUse.nothing,
    usesPlay: settings.choice<bool>(_play) ?? false,
  );

  static const _use = 'headset.use';
  static const _play = 'headset.play';

  final HeadsetUse use;

  /// Whether the play button does the same. Music doesn't pause with it during a call then.
  final bool usesPlay;

  void save(Settings settings) => settings
    ..setChoice(_use, use == HeadsetUse.nothing ? null : use.name)
    ..setChoice(_play, usesPlay ? true : null);

  @override
  bool operator ==(Object other) =>
      other is HeadsetChoice && other.use == use && other.usesPlay == usesPlay;

  @override
  int get hashCode => Object.hash(use, usesPlay);
}
