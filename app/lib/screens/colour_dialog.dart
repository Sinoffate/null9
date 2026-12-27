import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import '../theme/theme_file.dart';
import 'parts.dart';

/// Changes a colour with sliders or by its code. Answers true if the person keeps it.
class ColourDialog extends StatefulWidget {
  const ColourDialog({
    super.key,
    required this.label,
    required this.colour,
    required this.onChanged,
  });

  final String label;
  final Color colour;
  final ValueChanged<Color> onChanged;

  @override
  State<ColourDialog> createState() => _ColourDialogState();
}

class _ColourDialogState extends State<ColourDialog> {
  /// Kept as it is on the sliders: black would forget its hue.
  late HSVColor _colour = HSVColor.fromColor(widget.colour);
  late final _code = TextEditingController(text: writeColour(widget.colour));

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  void _slide(HSVColor colour) {
    final fixed = Color(colour.toColor().toARGB32());
    setState(() => _colour = colour);
    _code.text = writeColour(fixed);
    widget.onChanged(fixed);
  }

  void _type(String text) {
    final typed = readColour(text.trim());
    setState(() {
      if (typed != null) _colour = HSVColor.fromColor(typed);
    });
    if (typed != null) widget.onChanged(typed);
  }

  Widget _slider(
    String label,
    double value,
    double most,
    HSVColor Function(double) change,
  ) => MergeSemantics(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 15)),
        Slider(
          value: value,
          max: most,
          semanticFormatterCallback: (value) => '${value.round()}',
          onChanged: (value) => _slide(change(value)),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final isColour = readColour(_code.text.trim()) != null;
    return AlertDialog(
      title: Text('${widget.label} color'),
      scrollable: true,
      content: SizedBox(
        width: 360,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Container(
              height: 48,
              decoration: BoxDecoration(
                color: _colour.toColor(),
                border: Border.all(color: context.palette.muted),
                borderRadius: context.palette.corners,
              ),
            ),
            _slider('Hue', _colour.hue, 360, _colour.withHue),
            _slider(
              'Saturation',
              _colour.saturation * 100,
              100,
              (value) => _colour.withSaturation(value / 100),
            ),
            _slider(
              'Brightness',
              _colour.value * 100,
              100,
              (value) => _colour.withValue(value / 100),
            ),
            LabelledField(
              label: 'Code',
              hint: '#0d2b2f',
              controller: _code,
              onChanged: _type,
            ),
            if (!isColour) const Problem('Type a code such as #0d2b2f.'),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: isColour ? () => Navigator.pop(context, true) : null,
          child: const Text('Use it'),
        ),
      ],
    );
  }
}
