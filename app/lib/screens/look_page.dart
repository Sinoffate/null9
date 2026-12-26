import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../state/settings.dart';
import '../theme/look.dart';
import '../theme/palette.dart';
import '../theme/theme_file.dart';
import 'look_preview.dart';
import 'parts.dart';
import 'theme_files.dart';

/// Where people make the app their own. Every change shows at once.
class LookPage extends StatefulWidget {
  const LookPage({
    super.key,
    required this.settings,
    this.files = const SystemThemeFiles(),
  });

  final Settings settings;
  final ThemeFiles files;

  @override
  State<LookPage> createState() => _LookPageState();
}

class _LookPageState extends State<LookPage> {
  Settings get _settings => widget.settings;
  Look get _look => _settings.look;

  String? _problem;

  static const _changedName = 'My theme';

  void _pick(Look look) {
    setState(() => _problem = null);
    _settings.look = look;
  }

  void _change(Look look) => _pick(look.copyWith(name: _changedName));

  void _say(String text, {SnackBarAction? action}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(text), action: action));
  }

  Future<void> _save() async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _NameDialog(_look.name),
    );
    if (name == null || !mounted) return;
    final theme = _look.copyWith(name: name);
    _settings.saveTheme(theme);
    _pick(theme);
  }

  void _delete(Look theme) {
    _settings.deleteTheme(theme);
    _say(
      '${theme.name} is deleted.',
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () => _settings.saveTheme(theme),
      ),
    );
  }

  Future<void> _attempt(Future<void> Function() action) async {
    setState(() => _problem = null);
    try {
      await action();
    } on ThemeFileException catch (error) {
      if (mounted) setState(() => _problem = error.message);
    }
  }

  Future<void> _import(Future<List<int>?> Function() get) => _attempt(() async {
    final bytes = await get();
    if (bytes == null || !mounted) return;
    var theme = readTheme(bytes);
    // A theme from someone else must not replace one that is already here.
    final names = {
      for (final known in [...Look.readyMade, ..._settings.themes])
        if (known != theme) known.name,
    };
    final name = theme.name;
    for (var n = 2; names.contains(theme.name); n++) {
      theme = theme.copyWith(
        name: '${String.fromCharCodes(name.runes.take(34))} ($n)',
      );
    }
    if (!Look.readyMade.contains(theme)) _settings.saveTheme(theme);
    _pick(theme);
    _say('${theme.name} is imported.');
  });

  Future<void> _export() => _attempt(() async {
    // A name for a file, on every system.
    final name = _look.name
        .toLowerCase()
        .replaceAll(RegExp('[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-|-$'), '');
    final isSaved = await widget.files.save(
      name.isEmpty ? 'theme' : name,
      writeTheme(_look),
    );
    if (isSaved) _say('The theme is saved as a file.');
  });

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: writeTheme(_look)));
    _say('The theme is copied.');
  }

  Future<void> _editColour(
    String label,
    Color colour,
    Look Function(Color) change,
  ) async {
    final before = _look;
    final isKept = await showDialog<bool>(
      context: context,
      builder: (_) => _ColourDialog(
        label: label,
        colour: colour,
        onChanged: (picked) => _change(change(picked)),
      ),
    );
    if (isKept != true && mounted) _pick(before);
  }

  Widget _heading(String text) => Semantics(
    header: true,
    child: Padding(
      padding: const EdgeInsets.only(top: 28, bottom: 12),
      child: Text(
        text,
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
      ),
    ),
  );

  Widget _themes() => Wrap(
    spacing: 10,
    runSpacing: 10,
    children: [
      for (final theme in Look.readyMade)
        _ThemeCard(
          theme: theme,
          isPicked: theme == _look,
          onTap: () => _pick(theme),
        ),
      for (final theme in _settings.themes)
        _ThemeCard(
          theme: theme,
          isPicked: theme == _look,
          onTap: () => _pick(theme),
          onDelete: () => _delete(theme),
        ),
    ],
  );

  Widget _colours() {
    final look = _look;
    final palette = context.palette;
    Widget row(String label, Color colour, Look Function(Color) change) =>
        _ColourRow(
          label: label,
          colour: colour,
          onTap: () => _editColour(label, colour, change),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 4,
      children: [
        row('Channel list', look.list, (c) => _look.copyWith(list: c)),
        row(
          'Background',
          look.background,
          (c) => _look.copyWith(background: c),
        ),
        row('Text', look.text, (c) => _look.copyWith(text: c)),
        row(
          'Talking and mentions',
          look.accent,
          (c) => _look.copyWith(accent: c),
        ),
        const SizedBox(height: 4),
        if (palette.text != look.text)
          const Note(
            text:
                'The text is hard to read on this background, so the app uses '
                'a clearer shade of its color.',
          )
        else
          Text(
            palette.warning == look.accent
                ? 'Every color is easy to read on this background.'
                : 'The text is easy to read. Warnings use a clearer shade of '
                      'the color for talking.',
            style: TextStyle(fontSize: 15, color: palette.muted),
          ),
      ],
    );
  }

  Widget _layout() {
    final look = _look;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        _Choice(
          label: 'Channel list',
          value: look.side,
          choices: const {ListSide.left: 'Left', ListSide.right: 'Right'},
          onChanged: (side) => _change(_look.copyWith(side: side)),
        ),
        _Choice(
          label: 'Spacing',
          value: look.spacing,
          choices: const {Spacing.roomy: 'Roomy', Spacing.compact: 'Compact'},
          onChanged: (spacing) => _change(_look.copyWith(spacing: spacing)),
        ),
        _Choice(
          label: 'Corners',
          value: look.corners,
          choices: const {Corners.round: 'Round', Corners.square: 'Square'},
          onChanged: (corners) => _change(_look.copyWith(corners: corners)),
        ),
        _Choice(
          label: 'Text size',
          value: look.textSize,
          choices: const {
            TextSize.small: 'Small',
            TextSize.medium: 'Medium',
            TextSize.large: 'Large',
          },
          onChanged: (size) => _change(_look.copyWith(textSize: size)),
        ),
      ],
    );
  }

  Widget _buttons() => Wrap(
    spacing: 10,
    runSpacing: 10,
    children: [
      FilledButton(onPressed: _save, child: const Text('Save theme')),
      if (widget.files.canSave)
        OutlinedButton(
          onPressed: _export,
          child: const Text('Share as a file'),
        ),
      OutlinedButton(onPressed: _copy, child: const Text('Copy as text')),
      OutlinedButton(
        onPressed: () => _import(widget.files.open),
        child: const Text('Import a file'),
      ),
      OutlinedButton(
        onPressed: () => _import(themeFromClipboard),
        child: const Text('Paste a theme'),
      ),
    ],
  );

  List<Widget> _editor() => [
    _themes(),
    _heading('Colors'),
    _colours(),
    _heading('Layout'),
    _layout(),
    const SizedBox(height: 28),
    _buttons(),
    if (_problem case final problem?)
      Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Problem('$problem Nothing was changed.'),
      ),
    if (_settings.hasFailed)
      const Padding(
        padding: EdgeInsets.only(top: 16),
        child: Note(
          text:
              'Your choices could not be saved on this device, so they last '
              'until you close the app.',
        ),
      ),
  ];

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _settings,
    builder: (context, _) => LayoutBuilder(
      builder: (context, box) {
        const inset = EdgeInsets.fromLTRB(28, 4, 28, 28);
        if (box.maxWidth < 860) {
          return ListView(
            padding: inset,
            children: [
              const SizedBox(height: 260, child: LookPreview()),
              const SizedBox(height: 20),
              ..._editor(),
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 470,
              child: ListView(padding: inset, children: _editor()),
            ),
            const Expanded(
              child: Padding(
                padding: EdgeInsets.fromLTRB(0, 4, 28, 28),
                child: LookPreview(),
              ),
            ),
          ],
        );
      },
    ),
  );
}

class _ThemeCard extends StatelessWidget {
  const _ThemeCard({
    required this.theme,
    required this.isPicked,
    required this.onTap,
    this.onDelete,
  });

  final Look theme;
  final bool isPicked;
  final VoidCallback onTap;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final own = Palette.of(theme);
    final around = context.palette;
    Widget swatch(Color colour, double width) => Container(
      width: width,
      height: 14,
      decoration: BoxDecoration(
        color: colour,
        border: Border.all(color: own.text),
        borderRadius: BorderRadius.circular(4),
      ),
    );
    return SizedBox(
      width: 130,
      child: Stack(
        children: [
          Semantics(
            button: true,
            selected: isPicked,
            label: '${theme.name}, theme',
            excludeSemantics: true,
            onTap: onTap,
            child: Material(
              color: own.main,
              shape: RoundedRectangleBorder(
                borderRadius: around.corners,
                side: BorderSide(
                  width: 2,
                  color: isPicked ? around.warning : around.line,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onTap,
                child: Container(
                  width: double.infinity,
                  constraints: const BoxConstraints(minHeight: 76),
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 12,
                    children: [
                      Padding(
                        padding: EdgeInsets.only(
                          right: onDelete == null ? 0 : 28,
                        ),
                        child: Text(
                          theme.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 15, color: own.text),
                        ),
                      ),
                      Row(
                        spacing: 5,
                        children: [
                          swatch(theme.list, 30),
                          swatch(theme.accent, 14),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (onDelete case final onDelete?)
            Positioned(
              top: 0,
              right: 0,
              child: IconButton(
                tooltip: 'Delete ${theme.name}',
                color: own.text,
                iconSize: 18,
                onPressed: onDelete,
                icon: const Icon(Icons.delete_outline),
              ),
            ),
        ],
      ),
    );
  }
}

class _ColourRow extends StatelessWidget {
  const _ColourRow({
    required this.label,
    required this.colour,
    required this.onTap,
  });

  final String label;
  final Color colour;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      button: true,
      label: '$label color, ${writeColour(colour)}',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        borderRadius: palette.corners,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            spacing: 12,
            children: [
              Container(
                width: 52,
                height: 32,
                decoration: BoxDecoration(
                  color: colour,
                  border: Border.all(color: palette.muted),
                  borderRadius: palette.corners,
                ),
              ),
              Expanded(
                child: Text(label, style: const TextStyle(fontSize: 16)),
              ),
              Text(
                writeColour(colour),
                style: TextStyle(
                  fontFamily: Palette.codeFont,
                  fontSize: 15,
                  color: palette.muted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ColourDialog extends StatefulWidget {
  const _ColourDialog({
    required this.label,
    required this.colour,
    required this.onChanged,
  });

  final String label;
  final Color colour;
  final ValueChanged<Color> onChanged;

  @override
  State<_ColourDialog> createState() => _ColourDialogState();
}

class _ColourDialogState extends State<_ColourDialog> {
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

class _Choice<T extends Object> extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.value,
    required this.choices,
    required this.onChanged,
  });

  final String label;
  final T value;
  final Map<T, String> choices;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: label,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        children: [
          ExcludeSemantics(
            child: Text(label, style: const TextStyle(fontSize: 16)),
          ),
          SegmentedButton<T>(
            showSelectedIcon: false,
            style: SegmentedButton.styleFrom(
              backgroundColor: palette.panel,
              foregroundColor: palette.text,
              selectedBackgroundColor: palette.text,
              selectedForegroundColor: palette.main,
              side: BorderSide(color: palette.muted),
              shape: RoundedRectangleBorder(borderRadius: palette.corners),
              minimumSize: const Size(48, 48),
            ),
            segments: [
              for (final MapEntry(:key, value: text) in choices.entries)
                ButtonSegment(value: key, label: Text(text)),
            ],
            selected: {value},
            onSelectionChanged: (picked) => onChanged(picked.single),
          ),
        ],
      ),
    );
  }
}

class _NameDialog extends StatefulWidget {
  const _NameDialog(this.name);

  final String name;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _name = TextEditingController(text: widget.name);
  String? _problem;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    final name = _name.text.trim();
    final problem =
        themeNameProblem(name) ??
        (Look.readyMade.any((theme) => theme.name == name)
            ? 'A ready-made theme has that name. Choose another.'
            : null);
    if (problem == null) return Navigator.pop(context, name);
    setState(() => _problem = problem);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Save theme'),
    scrollable: true,
    content: SizedBox(
      width: 360,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          LabelledField(
            label: 'Name',
            controller: _name,
            autofocus: true,
            onSubmitted: _save,
          ),
          if (_problem case final problem?) Problem(problem),
          Text(
            'A theme of yours with the same name is replaced.',
            style: TextStyle(color: context.palette.muted),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _save, child: const Text('Save')),
    ],
  );
}
