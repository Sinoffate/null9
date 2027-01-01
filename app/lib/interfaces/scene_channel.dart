import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../theme/reading.dart';
import 'interface_host.dart';

/// A text channel on something that is part of a scene, as large as there is room.
class SceneChannel extends StatelessWidget {
  const SceneChannel({
    super.key,
    required this.host,
    required this.channel,
    this.onClose,
  });

  final InterfaceHost host;
  final Channel channel;
  final VoidCallback? onClose;

  /// With less, there is no room for a message above the box to write in.
  static const _least = 240.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final height = _least * ReadingScope.room(context);
      final part = host.channelPart(
        channel,
        onClose: onClose,
        hasTopic: box.maxWidth > 340 && box.maxHeight > 420,
      );
      // Many warnings about the call can take the room. Then this scrolls, and they stay.
      return SingleChildScrollView(
        reverse: true,
        physics: box.maxHeight >= height
            ? const NeverScrollableScrollPhysics()
            : null,
        child: SizedBox(
          height: box.maxHeight >= height ? box.maxHeight : height,
          child: part,
        ),
      );
    },
  );
}
