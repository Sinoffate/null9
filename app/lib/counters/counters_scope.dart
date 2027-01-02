import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../hotkeys/hotkeys.dart';
import '../state/session.dart';
import 'kept_counters.dart';

const counterIcon = Icons.pin_outlined;

/// Lets everything below it open the list of counters, and give one a hotkey or a file.
class CountersScope extends InheritedWidget {
  const CountersScope({
    super.key,
    required this.show,
    this.kept,
    this.hotkeys,
    required super.child,
  });

  /// Opens the counters of a channel.
  final void Function(Channel channel) show;

  /// What this device keeps about counters. Null on a phone, which has no OBS.
  final KeptCounters? kept;

  /// Null where the app can't watch keys.
  final Hotkeys? hotkeys;

  static CountersScope? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<CountersScope>();

  @override
  bool updateShouldNotify(CountersScope old) => false;
}

/// Keeps the counters of a channel up to date while [child] is on screen.
class CountersUpToDate extends StatefulWidget {
  const CountersUpToDate({
    super.key,
    required this.session,
    required this.channelId,
    required this.child,
  });

  final Session session;

  /// Null for none.
  final String? channelId;
  final Widget child;

  @override
  State<CountersUpToDate> createState() => _CountersUpToDateState();
}

class _CountersUpToDateState extends State<CountersUpToDate> {
  String? _shown;

  @override
  void initState() {
    super.initState();
    _show(widget.channelId);
  }

  @override
  void didUpdateWidget(CountersUpToDate old) {
    super.didUpdateWidget(old);
    _show(widget.channelId);
  }

  @override
  void dispose() {
    _show(null);
    super.dispose();
  }

  void _show(String? channelId) {
    final old = _shown;
    if (old == channelId) return;
    _shown = channelId;
    if (channelId != null) widget.session.counters.show(channelId);
    if (old != null) widget.session.counters.hide(old);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
