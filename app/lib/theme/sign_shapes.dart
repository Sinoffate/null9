import 'package:flutter/widgets.dart';

import 'sign_colours.dart';

/// Tells the signs in [child] whether those that differ only by colour have a second shape.
/// It goes away with the switch for what comes after 0.5.0, and then all of them have it.
class SignShapes extends InheritedWidget {
  const SignShapes({
    super.key,
    required this.hasSecond,
    this.colours = SignColours.theme,
    required super.child,
  });

  final bool hasSecond;

  /// What the person picked for signs, which every interface follows.
  final SignColours colours;

  static bool hasSecondIn(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SignShapes>()?.hasSecond ??
      false;

  static SignColours coloursIn(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SignShapes>()?.colours ??
      SignColours.theme;

  @override
  bool updateShouldNotify(SignShapes old) =>
      hasSecond != old.hasSecond || colours != old.colours;
}
