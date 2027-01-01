import 'package:material_ui/material_ui.dart';

import '../files/file_settings.dart';
import '../screens/day_themes.dart';
import '../screens/look_preview.dart';
import '../screens/menu_parts.dart';
import '../state/settings.dart';
import '../theme/half_of_day.dart';
import '../theme/look.dart';
import '../theme/palette.dart';
import '../theme/reading.dart';

/// Makes [theme] the person's own look, and lets them take that back. [half] says which of
/// their two themes it becomes, if they have one for the day and one for the night.
void useTheme(
  BuildContext context,
  Settings settings,
  Look theme, [
  HalfOfDay? half,
]) {
  final before = half == null ? settings.look : settings.themeFor(half);
  final known = settings.themes;
  final kept = settings.keepTheme(theme);
  void use(Look look) =>
      half == null ? settings.look = look : settings.setThemeFor(half, look);
  use(kept);
  final isNow = half == null || half == settings.half;
  ScaffoldMessenger.of(context)
    ..clearSnackBars()
    ..showSnackBar(
      SnackBar(
        content: Text(
          isNow
              ? 'You now use ${kept.name}. It is in your themes.'
              : '${kept.name} comes ${comingOf(context, settings, half)}.',
        ),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            use(before);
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
                    child: _UseButton(theme),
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

/// Asks for the day or the night first, if the person has a theme for each.
class _UseButton extends StatelessWidget {
  const _UseButton(this.theme);

  final Look theme;

  @override
  Widget build(BuildContext context) {
    final settings = FileSettings.of(context);
    // It can be here under another name.
    bool isThis(Look look) => look.copyWith(name: theme.name) == theme;
    Widget button({required bool isUsed, VoidCallback? onPressed}) =>
        FilledButton(
          onPressed: isUsed ? null : onPressed,
          child: Text(isUsed ? 'In use' : 'Use this theme'),
        );
    if (settings == null) return button(isUsed: false);
    if (!settings.followsDay) {
      return button(
        isUsed: isThis(settings.look),
        onPressed: () => useTheme(context, settings, theme),
      );
    }
    bool isFor(HalfOfDay half) => isThis(settings.themeFor(half));
    return MenuAnchor(
      menuChildren: [
        MenuHeading(theme.name),
        for (final half in HalfOfDay.values)
          MenuRow(
            icon: iconOfHalf(half),
            text: 'For the ${half.name}',
            onPressed: isFor(half)
                ? null
                : () => useTheme(context, settings, theme, half),
          ),
      ],
      builder: (_, menu, _) => button(
        isUsed: HalfOfDay.values.every(isFor),
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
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
