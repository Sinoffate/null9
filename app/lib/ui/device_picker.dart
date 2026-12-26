import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';

/// A menu of microphones or speakers. Shows nothing when there is no choice.
class DevicePicker extends StatefulWidget {
  const DevicePicker({
    super.key,
    required this.label,
    required this.load,
    required this.onPicked,
  });

  final String label;
  final Future<List<AudioDevice>> Function() load;
  final void Function(AudioDevice device) onPicked;

  @override
  State<DevicePicker> createState() => _DevicePickerState();
}

class _DevicePickerState extends State<DevicePicker> {
  List<AudioDevice> _devices = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  // Runs again each time the menu opens, for devices plugged in since.
  Future<void> _load() async {
    final devices = await widget.load();
    if (mounted) setState(() => _devices = devices);
  }

  @override
  Widget build(BuildContext context) {
    if (_devices.isEmpty) return const SizedBox.shrink();
    return MenuAnchor(
      onOpen: _load,
      menuChildren: [
        for (final device in _devices)
          MenuItemButton(
            onPressed: () => widget.onPicked(device),
            child: Text(device.name),
          ),
      ],
      builder: (context, menu, _) => OutlinedButton(
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        child: Text(widget.label),
      ),
    );
  }
}
