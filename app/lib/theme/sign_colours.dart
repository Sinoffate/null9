import 'dart:ui';

/// The colours of the signs about people and calls, which each person picks for themselves.
/// No theme, server or time of day changes them, and no theme holds them.
enum SignColours {
  theme("The theme's colors", 'As the theme has them'),
  blueOrange('Blue and orange', 'If you mix up red and green'),
  tealPink('Teal and pink', 'If you mix up blue and yellow'),
  none('Without color', 'Only shapes, words, light and dark');

  const SignColours(this.label, this.about);

  final String label;
  final String about;

  /// The set for a dark ground or a light one. Null for the colours of the theme and for
  /// those of its text.
  SignSet? on({required bool dark}) => switch (this) {
    theme || none => null,
    blueOrange =>
      dark
          ? const (
              talking: Color(0xFF6BB8FF),
              warning: Color(0xFFFFB020),
              calm: Color(0xFFFFFFFF),
            )
          : const (
              talking: Color(0xFF0B5CAD),
              warning: Color(0xFF9A5200),
              calm: Color(0xFF000000),
            ),
    tealPink =>
      dark
          ? const (
              talking: Color(0xFF3FE0C8),
              warning: Color(0xFFFF8A94),
              calm: Color(0xFFFFFFFF),
            )
          : const (
              talking: Color(0xFF00695C),
              warning: Color(0xFFB3123A),
              calm: Color(0xFF000000),
            ),
  };
}

/// Who talks, what is live and what waits for this person; what is wrong; and what asks
/// nobody for anything.
typedef SignSet = ({Color talking, Color warning, Color calm});
