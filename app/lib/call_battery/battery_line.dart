import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import 'battery_use.dart';
import 'call_battery.dart';

/// What the phone's battery lost, in muted text. It has no height while there is nothing to
/// say.
class BatteryLine extends StatelessWidget {
  /// In the call so far.
  const BatteryLine.soFar({super.key, required this.battery})
    : _channelId = null;

  /// In the last call, if it was in [channelId].
  const BatteryLine.lastIn(String channelId, {super.key, required this.battery})
    : _channelId = channelId;

  final CallBattery battery;
  final String? _channelId;

  @override
  Widget build(BuildContext context) {
    final line = ListenableBuilder(
      listenable: battery,
      builder: (context, _) {
        final channelId = _channelId;
        final use = channelId == null
            ? battery.soFar
            : battery.lastIn(channelId);
        return use == null
            ? const SizedBox.shrink()
            : _Line(use: use, isOver: channelId != null);
      },
    );
    return _channelId == null ? _Looks(battery: battery, child: line) : line;
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.use, required this.isOver});

  final BatteryUse use;
  final bool isOver;

  @override
  Widget build(BuildContext context) {
    final muted = context.palette.muted;
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Divider(height: 25),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              Icon(Icons.battery_5_bar, size: 20, color: muted),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(
                      use.inWords(isOver: isOver),
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.4,
                        color: isOver ? muted : null,
                      ),
                    ),
                    Text(
                      use.meaning,
                      style: TextStyle(fontSize: 14, height: 1.4, color: muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Asks for new numbers while somebody can see them.
class _Looks extends StatefulWidget {
  const _Looks({required this.battery, required this.child});

  final CallBattery battery;
  final Widget child;

  @override
  State<_Looks> createState() => _LooksState();
}

class _LooksState extends State<_Looks> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    widget.battery.look();
    _timer = Timer.periodic(
      const Duration(minutes: 1),
      (_) => widget.battery.look(),
    );
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
