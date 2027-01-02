import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../screens/menu_parts.dart';
import 'device_watch.dart';

/// A menu of microphones or speakers, and what else belongs to them. Shows nothing when
/// there is no choice.
class DevicePicker extends StatefulWidget {
  const DevicePicker({
    super.key,
    required this.label,
    required this.load,
    required this.onPicked,
    this.more = const [],
  });

  final String label;
  final Future<List<AudioDevice>> Function() load;
  final void Function(AudioDevice device) onPicked;

  /// Other entries, below the devices.
  final List<Widget> more;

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
    if (devices.isEmpty && widget.more.isEmpty) return const SizedBox.shrink();
    return MenuAnchor(
      menuChildren: [
        for (final device in devices)
          if (!device.isSystemChoice)
            MenuItemButton(
              onPressed: () => widget.onPicked(device),
              child: Text(device.name),
            ),
        if (devices.isNotEmpty && widget.more.isNotEmpty) const MenuLine(),
        ...widget.more,
      ],
      builder: (context, menu, _) => OutlinedButton(
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        child: Text(widget.label),
      ),
    );
  }
}
