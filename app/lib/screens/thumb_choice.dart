import 'package:material_ui/material_ui.dart';

import '../interfaces/app_interface.dart' show chosenInterface;
import '../state/settings.dart';
import '../theme/palette.dart';
import 'one_hand.dart';
import 'parts.dart';

/// Where the buttons of a call stand on this phone.
class ThumbChoice extends StatelessWidget {
  const ThumbChoice({super.key, required this.settings});

  final Settings settings;

  static const _choices = [
    (null, 'As usual', 'Beside each other at the bottom'),
    (
      CallThumb.left,
      'Left thumb',
      'Mute in the left corner, leave far from it',
    ),
    (
      CallThumb.right,
      'Right thumb',
      'Mute in the right corner, leave far from it',
    ),
  ];

  String? _limit(BuildContext context) => switch (thumbLimit(
    context,
    settings,
  )) {
    null => null,
    ThumbLimit.interface =>
      '${chosenInterface(settings)!.name} has its own place for the buttons, so '
          'this does nothing there.',
    ThumbLimit.tablet => 'On a tablet, this does nothing.',
    ThumbLimit.sideways =>
      'While the phone is held sideways, the buttons stand as usual.',
  };

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 10,
    children: [
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Buttons of a call', style: TextStyle(fontSize: 16)),
          Text(
            'Where mute, deafen, "More" and leave stand. For this phone only.',
            style: TextStyle(fontSize: 14, color: context.palette.muted),
          ),
        ],
      ),
      if (_limit(context) case final limit? when settings.callThumb != null)
        Note(icon: Icons.info_outline, text: limit),
      for (final (thumb, title, text) in _choices)
        _Card(
          thumb: thumb,
          title: title,
          text: text,
          isPicked: settings.callThumb == thumb,
          onTap: () => settings.callThumb = thumb,
        ),
    ],
  );
}

class _Card extends StatelessWidget {
  const _Card({
    required this.thumb,
    required this.title,
    required this.text,
    required this.isPicked,
    required this.onTap,
  });

  final CallThumb? thumb;
  final String title;
  final String text;
  final bool isPicked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      button: true,
      inMutuallyExclusiveGroup: true,
      checked: isPicked,
      label: '$title. $text',
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: palette.panel,
        shape: RoundedRectangleBorder(
          borderRadius: palette.corners,
          side: BorderSide(
            width: 2,
            color: isPicked ? palette.warning : Colors.transparent,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              spacing: 14,
              children: [
                CustomPaint(
                  size: const Size(64, 84),
                  painter: _Drawing(thumb, palette),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        text,
                        style: TextStyle(fontSize: 14, color: palette.muted),
                      ),
                    ],
                  ),
                ),
                if (isPicked) Icon(Icons.check, color: palette.warning),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A small phone with the buttons where they would stand.
class _Drawing extends CustomPainter {
  const _Drawing(this.thumb, this.palette);

  final CallThumb? thumb;
  final Palette palette;

  @override
  void paint(Canvas canvas, Size size) {
    void box(double left, double top, double width, double height, Color c) =>
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(left, top, width, height),
            const Radius.circular(3),
          ),
          Paint()..color = c,
        );
    final outline = RRect.fromRectAndRadius(
      (Offset.zero & size).deflate(1),
      const Radius.circular(8),
    );
    canvas
      ..drawRRect(outline, Paint()..color = palette.bar)
      ..drawRRect(
        outline,
        Paint()
          ..color = palette.muted
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    for (final (n, width) in const [30.0, 38.0, 30.0].indexed) {
      box(7, 12 + n * 11, width, 5, palette.selection);
    }
    final (left, colours) = switch (thumb) {
      null => (
        [28.0, 39.0, 50.0],
        [palette.listMuted, palette.listMuted, palette.leave],
      ),
      CallThumb.left || CallThumb.right => (
        [7.0, 18.0, 29.0, 50.0],
        [
          palette.listAccent,
          palette.listMuted,
          palette.listMuted,
          palette.leave,
        ],
      ),
    };
    for (final (n, at) in left.indexed) {
      box(
        thumb == CallThumb.right ? size.width - 8 - at : at,
        size.height - 17,
        8,
        9,
        colours[n],
      );
    }
  }

  @override
  bool shouldRepaint(_Drawing old) =>
      old.thumb != thumb || old.palette != palette;
}
