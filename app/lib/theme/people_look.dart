import 'package:material_ui/material_ui.dart';

/// How the pictures and names of people look on a page with a style of its own. It is part of
/// the page's theme.
@immutable
class PeopleLook extends ThemeExtension<PeopleLook> {
  const PeopleLook({required this.name});

  /// For the name above a message. Pictures are square, and black and white.
  final TextStyle name;

  static PeopleLook? of(BuildContext context) =>
      Theme.of(context).extension<PeopleLook>();

  @override
  PeopleLook copyWith() => this;

  @override
  PeopleLook lerp(PeopleLook? other, double t) =>
      t < 0.5 ? this : other ?? this;
}

/// Draws [child] in black and white.
class BlackAndWhite extends StatelessWidget {
  const BlackAndWhite({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ColorFiltered(
    colorFilter: const ColorFilter.matrix([
      0.2126, 0.7152, 0.0722, 0, 0, //
      0.2126, 0.7152, 0.0722, 0, 0,
      0.2126, 0.7152, 0.0722, 0, 0,
      0, 0, 0, 1, 0,
    ]),
    child: child,
  );
}
