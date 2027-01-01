import '../state/settings.dart';

/// What a person chose about reading messages out loud. It stays on this device, because the
/// voices are different on each one.
extension type ReadAloudChoices(Settings settings) {
  static const _on = 'read_aloud.on';
  static const _voice = 'read_aloud.voice';
  static const _volume = 'read_aloud.volume';
  static const _speed = 'read_aloud.speed';
  static const _private = 'read_aloud.private';
  static const _channel = 'read_aloud.channel.';

  /// Only for who tries what comes after 0.5.0.
  bool get isOffered => settings.triesLater;

  bool get isOn => isOffered && (settings.choice<bool>(_on) ?? false);
  set isOn(bool on) => settings.setChoice(_on, on ? true : null);

  /// Null for the system's own choice.
  String? get voiceId => settings.choice<String>(_voice);
  set voiceId(String? id) => settings.setChoice(_voice, id);

  /// From 0 to 1.
  double get volume =>
      (settings.choice<num>(_volume) ?? 0.8).toDouble().clamp(0, 1);
  set volume(double volume) => settings.setChoice(_volume, volume);

  /// How many times faster than usual.
  double get speed =>
      (settings.choice<num>(_speed) ?? 1).toDouble().clamp(0.5, 2);
  set speed(double speed) => settings.setChoice(_speed, speed);

  /// Private messages too. The switch for reading doesn't turn this on.
  bool get readsPrivate => settings.choice<bool>(_private) ?? false;
  set readsPrivate(bool on) => settings.setChoice(_private, on ? true : null);

  bool reads(String channelId) =>
      settings.choice<bool>('$_channel$channelId') ?? false;
  void setReads(String channelId, {required bool isOn}) =>
      settings.setChoice('$_channel$channelId', isOn ? true : null);
}
