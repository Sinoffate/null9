import 'dart:ui';

/// The color that someone chose for their name. Its [name] is the word that the server
/// knows it by, and no other word may be added without the server.
enum NameEffect {
  sky('Sky', [Color(0xFF8FD0FF)], [Color(0xFF1B6396)]),
  violet('Violet', [Color(0xFFC3B0FF)], [Color(0xFF6A48B8)]),
  rose('Rose', [Color(0xFFFFB3D1)], [Color(0xFFA8336A)]),
  sand('Sand', [Color(0xFFDCCBAC)], [Color(0xFF75592C)]),
  ocean(
    'Ocean',
    [Color(0xFF7FE0E6), Color(0xFFA3C0FF)],
    [Color(0xFF0F6C72), Color(0xFF2B59A8)],
  ),
  dusk(
    'Dusk',
    [Color(0xFFA9B8FF), Color(0xFFF0B0E4)],
    [Color(0xFF4650A8), Color(0xFF93307F)],
  ),
  orchid(
    'Orchid',
    [Color(0xFFF3A9EA), Color(0xFFFFD3E2)],
    [Color(0xFF8D2F86), Color(0xFFA8336A)],
  ),
  frost(
    'Frost',
    [Color(0xFFF4FBFF), Color(0xFF9FDCF2)],
    [Color(0xFF3A5866), Color(0xFF17688F)],
  );

  const NameEffect(this.title, this.onDark, this.onLight);

  /// Null for null, and for a word from a newer app.
  static NameEffect? named(String? word) => values.asNameMap()[word];

  final String title;

  /// One color, or those of the first and the last letter.
  final List<Color> onDark, onLight;
}

/// The frame that someone chose for their picture. The same rules as for [NameEffect].
enum PictureFrame {
  ring('Ring', Color(0xFF8FD0FF), Color(0xFF1B6396)),
  double('Double', Color(0xFFC3B0FF), Color(0xFF6A48B8)),
  dots('Dots', Color(0xFFDCCBAC), Color(0xFF75592C)),
  waves('Waves', Color(0xFF7FE0E6), Color(0xFF0F6C72)),
  leaves('Leaves', Color(0xFFA6D99A), Color(0xFF2F6D35)),
  petals('Petals', Color(0xFFFFB3D1), Color(0xFFA8336A)),
  stars('Stars', Color(0xFFCFD8FF), Color(0xFF4650A8)),
  pixels('Pixels', Color(0xFFF3A9EA), Color(0xFF8D2F86));

  const PictureFrame(this.title, this.onDark, this.onLight);

  static PictureFrame? named(String? word) => values.asNameMap()[word];

  final String title;
  final Color onDark, onLight;
}
