import 'package:flutter/widgets.dart';

/// Tells the signs in [child] whether those that differ only by colour have a second shape.
/// It goes away with the switch for what comes after 0.5.0, and then all of them have it.
class SignShapes extends InheritedWidget {
  const SignShapes({super.key, required this.hasSecond, required super.child});

  final bool hasSecond;

  static bool hasSecondIn(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SignShapes>()?.hasSecond ??
      false;

  @override
  bool updateShouldNotify(SignShapes old) => hasSecond != old.hasSecond;
}
