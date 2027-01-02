import 'package:material_ui/material_ui.dart';

import '../call/watching.dart';
import '../stream_details/hover_panel.dart';

/// Opens the choice between the two sizes of a share, for this person alone.
class PictureSizeButton extends StatelessWidget {
  const PictureSizeButton({
    super.key,
    required this.watching,
    required this.share,
    this.onHold,
  });

  final Watching watching;
  final WatchedShare share;

  /// Hears whether the panel is open.
  final ValueChanged<bool>? onHold;

  static (String, String) _inWords(PictureChoice choice) => switch (choice) {
    PictureChoice.automatic => (
      'Automatic',
      'As sharp as its place on your screen and your connection allow',
    ),
    PictureChoice.sharp => (
      'Sharp',
      'Light only while your connection is too slow',
    ),
    PictureChoice.light => (
      'Light',
      'Fewer lines, and much less data for you to load',
    ),
  };

  @override
  Widget build(BuildContext context) => HoverPanel(
    label: "Sharpness of ${share.name}'s screen",
    icon: Icons.high_quality_outlined,
    onOpen: onHold,
    builder: (context) => RadioGroup<PictureChoice>(
      groupValue: share.choice,
      onChanged: (choice) => watching.chooseSize(share, choice!),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final choice in PictureChoice.values)
            RadioListTile(
              contentPadding: EdgeInsets.zero,
              value: choice,
              title: Text(_inWords(choice).$1),
              subtitle: Text(_inWords(choice).$2),
            ),
        ],
      ),
    ),
  );
}
