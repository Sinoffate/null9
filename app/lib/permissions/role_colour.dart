import 'package:material_ui/material_ui.dart';

import '../screens/colour_dialog.dart';
import '../theme/look.dart';
import '../theme/palette.dart';
import 'parts.dart';

/// None is close to the yellow of talking or the coral of warnings.
const offeredColours = {
  'Blue': Color(0xFF6FA8FF),
  'Sky': Color(0xFF7FD4FF),
  'Teal': Color(0xFF4FD1C5),
  'Green': Color(0xFF7CD992),
  'Violet': Color(0xFFB99AFF),
  'Magenta': Color(0xFFE58CF0),
  'Pink': Color(0xFFFF9ECB),
  'Silver': Color(0xFFB4C2CC),
};

/// Picks the colour of a role, and shows [exampleName] in it.
class RoleColourPicker extends StatelessWidget {
  const RoleColourPicker({
    super.key,
    required this.colour,
    required this.exampleName,
    required this.onChanged,
  });

  final Color? colour;
  final String exampleName;

  /// Null when this person may not change it.
  final ValueChanged<Color?>? onChanged;

  Future<void> _pickOther(BuildContext context) async {
    var picked = colour ?? offeredColours.values.first;
    final isKept = await showDialog<bool>(
      context: context,
      builder: (_) => ColourDialog(
        label: 'Role',
        colour: picked,
        onChanged: (colour) => picked = colour,
      ),
    );
    if (isKept ?? false) onChanged!(picked);
  }

  Widget _example(BuildContext context, Look look) {
    final palette = Palette.of(look);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: palette.main,
        border: Border.all(color: context.palette.muted),
        borderRadius: context.palette.corners,
      ),
      child: Text(
        exampleName,
        style: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.bold,
          color: palette.roleOnMain(colour) ?? palette.text,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const themes = [Look.standard, Look.light];
    final colour = this.colour;
    final onChanged = this.onChanged;
    final isOther = colour != null && !offeredColours.containsValue(colour);
    Widget choice(String name, Color? offer) => ColourSwatch(
      name: name,
      colour: offer,
      isPicked: colour == offer,
      onTap: onChanged == null ? null : () => onChanged(offer),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 10,
      children: [
        const SectionTitle('Color'),
        const Muted(
          "People's names have the color of their highest role that has one.",
        ),
        Wrap(
          spacing: 4,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            choice('No color', null),
            for (final MapEntry(:key, :value) in offeredColours.entries)
              choice(key, value),
            if (isOther) choice('Your own', colour),
            TextButton(
              onPressed: onChanged == null ? null : () => _pickOther(context),
              child: const Text('Other color'),
            ),
          ],
        ),
        if (colour != null) ...[
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [for (final look in themes) _example(context, look)],
          ),
          if (themes.any(
            (look) => Palette.of(look).roleOnMain(colour) != colour,
          ))
            const Muted(
              'Null9 makes this lighter or darker where it would be hard to '
              'read.',
            ),
        ],
      ],
    );
  }
}

/// One colour to pick, or none.
class ColourSwatch extends StatelessWidget {
  const ColourSwatch({
    super.key,
    required this.name,
    required this.colour,
    required this.isPicked,
    required this.onTap,
  });

  final String name;
  final Color? colour;
  final bool isPicked;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final colour = this.colour;
    return Semantics(
      label: name,
      button: true,
      inMutuallyExclusiveGroup: true,
      checked: isPicked,
      enabled: onTap != null,
      excludeSemantics: true,
      onTap: onTap,
      child: Tooltip(
        message: name,
        child: InkWell(
          borderRadius: palette.corners,
          onTap: onTap,
          child: Container(
            width: 48,
            height: 48,
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              border: Border.all(
                width: 2,
                color: isPicked ? palette.text : Colors.transparent,
              ),
              borderRadius: palette.corners,
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colour,
                border: Border.all(color: palette.muted),
                borderRadius: palette.corners,
              ),
              child: colour == null
                  ? Icon(Icons.block, size: 20, color: palette.muted)
                  : isPicked
                  ? Icon(Icons.check, size: 20, color: Palette.inkOn(colour))
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}
