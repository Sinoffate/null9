import '../health/machine_health.dart';
import '../state/settings.dart';

/// Tells the person who runs the server about each warning once, also over a restart of the
/// app. What may not show now waits until it may.
class HostWarnings {
  HostWarnings({
    required this._device,
    required this._mayShow,
    required this._show,
    required this._clear,
  });

  static const _told = 'told_health_warnings';

  /// More than there can be at the same time, so that none comes back.
  static const _mostTold = 20;

  final Settings _device;
  final bool Function() _mayShow;
  final void Function(HealthWarning warning) _show;
  final void Function(HealthPart about) _clear;

  List<HealthWarning> _now = const [];

  /// Takes in all that there is to warn about now.
  void hear(List<HealthWarning> warnings) {
    final left = {for (final warning in warnings) warning.about};
    for (final warning in _now) {
      if (!left.contains(warning.about)) _clear(warning.about);
    }
    _now = warnings;
    tell();
  }

  /// Shows what is new, if it may.
  void tell() {
    if (_now.isEmpty || !_mayShow()) return;
    final told = [...?_device.choice<String>(_told)?.split(' ')];
    final fresh = [
      for (final warning in _now)
        if (!told.contains(warning.id)) warning,
    ];
    if (fresh.isEmpty) return;
    told.addAll(fresh.map((warning) => warning.id));
    final extra = told.length - _mostTold;
    // First, because the settings tell everyone who listens, and that leads back here.
    _device.setChoice(_told, told.skip(extra < 0 ? 0 : extra).join(' '));
    fresh.forEach(_show);
  }
}
