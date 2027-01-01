import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import 'device_watch.dart';

/// A menu of microphones or speakers. Shows nothing when there is no choice.
class DevicePicker extends StatefulWidget {
  const DevicePicker({
    super.key,
    required this.label,
    required this.load,
    required this.onPicked,
    this.below,
  });

  final String label;
  final Future<List<AudioDevice>> Function() load;
  final void Function(AudioDevice device) onPicked;

  /// More to choose, in the same menu.
  final Widget? below;

  @override
  State<DevicePicker> createState() => _DevicePickerState();
}

class _DevicePickerState extends State<DevicePicker> {
  late final _watch = DeviceWatch(() => widget.load(), () => setState(() {}));

  @override
  void initState() {
    super.initState();
    _watch;
  }

  @override
  void dispose() {
    _watch.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final devices = _watch.devices;
    if (devices.isEmpty && widget.below == null) return const SizedBox.shrink();
    return MenuAnchor(
      menuChildren: [
        for (final device in devices)
          if (!device.isSystemChoice)
            MenuItemButton(
              onPressed: () => widget.onPicked(device),
              child: Text(device.name),
            ),
        if (widget.below case final below?) ...[
          if (devices.isNotEmpty) const Divider(),
          below,
        ],
      ],
      builder: (context, menu, _) => OutlinedButton(
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        child: Text(widget.label),
      ),
    );
  }
}
