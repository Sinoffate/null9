import 'package:material_ui/material_ui.dart';

import '../files/file_settings.dart';
import '../screens/look_preview.dart';
import '../state/settings.dart';
import '../theme/look.dart';
import '../theme/palette.dart';
import '../theme/reading.dart';

/// Makes [theme] the person's own look, and lets them take that back.
void useTheme(BuildContext context, Settings settings, Look theme) {
  final before = settings.look;
  final known = settings.themes;
  final kept = settings.keepTheme(theme);
  settings.look = kept;
  ScaffoldMessenger.of(context)
    ..clearSnackBars()
    ..showSnackBar(
      SnackBar(
        content: Text('You now use ${kept.name}. It is in your themes.'),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            settings.look = before;
            if (!known.contains(kept)) settings.deleteTheme(kept);
          },
        ),
      ),
    );
}

/// A theme that someone shared, as the app would look with it.
class ThemeCard extends StatelessWidget {
  const ThemeCard({
    super.key,
    required this.theme,
    this.note,
    this.actions = const [],
  });

  static const width = 320.0;

  final Look theme;

  /// Under the name, such as who shared it.
  final String? note;

  /// Beside the button to use it.
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final settings = FileSettings.of(context);
    final isUsed =
        settings != null && settings.look.copyWith(name: theme.name) == theme;
    return Container(
      width: width,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: palette.panel,
        borderRadius: palette.corners,
      ),
      foregroundDecoration: BoxDecoration(
        border: Border.all(color: palette.line),
        borderRadius: palette.corners,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(height: 150, child: _SmallPreview(theme)),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
            child: Text(
              theme.name,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ),
          if (note case final note?)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 2, 12, 0),
              child: Text(
                note,
                style: TextStyle(fontSize: 14, color: palette.muted),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
            child: Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: FilledButton(
                      onPressed: isUsed || settings == null
                          ? null
                          : () => useTheme(context, settings, theme),
                      child: Text(isUsed ? 'In use' : 'Use this theme'),
                    ),
                  ),
                ),
                ...actions,
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The preview from the look settings, made smaller.
class _SmallPreview extends StatelessWidget {
  const _SmallPreview(this.theme);

  final Look theme;

  @override
  Widget build(BuildContext context) {
    final own = Palette.of(theme);
    return RepaintBoundary(
      child: FittedBox(
        fit: BoxFit.cover,
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: ThemeCard.width * 1.7,
          height: 150 * 1.7,
          // It shows the text size of the theme, not of this device.
          child: MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(own.textScale)),
            // Nor what this person needs to read more easily, which is no part of a theme.
            child: ReadingScope(
              reading: Reading.normal,
              child: Theme(
                data: own.theme,
                child: DefaultTextStyle.merge(
                  style: TextStyle(color: own.text),
                  child: const LookPreview(isSmall: true),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
