import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';

/// Gives a part of an interface the colours of [palette] in place of those of the theme.
class SceneTheme extends StatelessWidget {
  const SceneTheme({
    super.key,
    required this.palette,
    this.style,
    required this.child,
  });

  final Palette palette;

  /// For plain text. Null for the app's own.
  final TextStyle? style;
  final Widget child;

  /// Made once for each palette, because a new one makes every button fade.
  static ThemeData themeOf(Palette palette) =>
      _themes[palette] ??= palette.theme;

  static final _themes = Expando<ThemeData>();

  @override
  Widget build(BuildContext context) {
    final theme = themeOf(palette);
    // The app sets this one from its theme, high above everything here.
    return Theme(
      data: theme,
      child: DefaultSelectionStyle(
        cursorColor: palette.warning,
        selectionColor: palette.warning.withValues(alpha: 0.4),
        child: DefaultTextStyle(
          style: style ?? theme.textTheme.bodyMedium!,
          child: child,
        ),
      ),
    );
  }
}
