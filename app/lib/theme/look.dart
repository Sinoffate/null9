import 'dart:ui';

import 'package:flutter/foundation.dart';

import 'theme_picture.dart';

enum ListSide { left, right }

enum Spacing { roomy, compact }

/// [raised] is square, and buttons and windows also get a light and a dark edge.
enum Corners { round, square, raised }

enum TextSize { small, medium, large }

/// What is drawn behind the messages. The names are in theme files, so they stay.
enum Scene {
  none,
  grid,
  rain,
  stars,
  city,
  aurora,
  embers,
  waves,
  petals,
  contours,
  peaks,
}

/// Everything a person chooses about how the app looks. The rest is worked out
/// from these by `Palette`.
@immutable
class Look {
  const Look({
    required this.name,
    required this.list,
    required this.background,
    required this.text,
    required this.accent,
    this.side = ListSide.left,
    this.spacing = Spacing.compact,
    this.corners = Corners.round,
    this.textSize = TextSize.medium,
    this.scene = Scene.none,
    this.sceneColour = const Color(0xFF3D7F86),
    this.picture,
  }) : assert(picture == null || scene == Scene.none);

  static const standard = Look(
    name: 'Null9 dark',
    list: Color(0xFF0D2B2F),
    background: Color(0xFF122022),
    text: Color(0xFFEAF3F0),
    accent: Color(0xFFFFD24D),
  );

  static const light = Look(
    name: 'Daylight',
    list: Color(0xFF123B40),
    background: Color(0xFFFFFFFF),
    text: Color(0xFF10272A),
    accent: Color(0xFFFFD24D),
  );

  static const readyMade = [
    standard,
    Look(
      name: 'Night train',
      list: Color(0xFF241A33),
      background: Color(0xFF17131F),
      text: Color(0xFFF1EBF7),
      accent: Color(0xFFFF9ECB),
    ),
    Look(
      name: 'Ember',
      list: Color(0xFF3A1712),
      background: Color(0xFF1E1412),
      text: Color(0xFFF8EBE6),
      accent: Color(0xFFFFB347),
    ),
    Look(
      name: 'Harbor',
      list: Color(0xFF12305C),
      background: Color(0xFF0F1B2E),
      text: Color(0xFFE8F0FB),
      accent: Color(0xFF7FD4FF),
    ),
    Look(
      name: 'Pure contrast',
      list: Color(0xFF000000),
      background: Color(0xFF000000),
      text: Color(0xFFFFFFFF),
      accent: Color(0xFFFFE600),
    ),
    // The green game launcher of the early 2000s.
    Look(
      name: 'Nostalgia',
      list: Color(0xFF4C5844),
      background: Color(0xFF3E4637),
      text: Color(0xFFD8DED3),
      accent: Color(0xFFC4B550),
      spacing: Spacing.compact,
      corners: Corners.raised,
    ),
    Look(
      name: 'Neon grid',
      list: Color(0xFF1E0D42),
      background: Color(0xFF120826),
      text: Color(0xFFF4EAFF),
      accent: Color(0xFF3DF0FF),
      scene: Scene.grid,
      sceneColour: Color(0xFFFF3DB8),
    ),
    Look(
      name: 'Code rain',
      list: Color(0xFF07170D),
      background: Color(0xFF040A06),
      text: Color(0xFFD9F7E2),
      accent: Color(0xFF6BFF9A),
      corners: Corners.square,
      scene: Scene.rain,
      sceneColour: Color(0xFF1FC75B),
    ),
    Look(
      name: 'Deep space',
      list: Color(0xFF121840),
      background: Color(0xFF090C1E),
      text: Color(0xFFE9EDFF),
      accent: Color(0xFFC2A8FF),
      scene: Scene.stars,
      sceneColour: Color(0xFF5B7CFF),
    ),
    Look(
      name: 'Night city',
      list: Color(0xFF1C1035),
      background: Color(0xFF0F0D1C),
      text: Color(0xFFF2EEFA),
      accent: Color(0xFFF5F04A),
      corners: Corners.square,
      scene: Scene.city,
      sceneColour: Color(0xFFFF2E88),
    ),
    Look(
      name: 'Northern lights',
      list: Color(0xFF0D2633),
      background: Color(0xFF08151D),
      text: Color(0xFFE6F5F3),
      accent: Color(0xFFB79CFF),
      scene: Scene.aurora,
      sceneColour: Color(0xFF2FE6A0),
    ),
    Look(
      name: 'Dragon forge',
      list: Color(0xFF31100A),
      background: Color(0xFF150B09),
      text: Color(0xFFFBEDE4),
      accent: Color(0xFFFFC95C),
      scene: Scene.embers,
      sceneColour: Color(0xFFFF4D14),
    ),
    Look(
      name: 'Deep sea',
      list: Color(0xFF07304A),
      background: Color(0xFF05161F),
      text: Color(0xFFE2F4FA),
      accent: Color(0xFF63E6FF),
      scene: Scene.waves,
      sceneColour: Color(0xFF0E8FB8),
    ),
    Look(
      name: 'Cherry blossom',
      list: Color(0xFF3B1D35),
      background: Color(0xFF1D121D),
      text: Color(0xFFFBECF4),
      accent: Color(0xFFFFC2DC),
      scene: Scene.petals,
      sceneColour: Color(0xFFFF6FAE),
    ),
    Look(
      name: 'Field map',
      list: Color(0xFF232B17),
      background: Color(0xFF12160D),
      text: Color(0xFFEEF1E2),
      accent: Color(0xFFDDE86A),
      scene: Scene.contours,
      sceneColour: Color(0xFF8DA84E),
    ),
    Look(
      name: 'Arctic day',
      list: Color(0xFF123A5C),
      background: Color(0xFFF4F9FD),
      text: Color(0xFF0D2233),
      accent: Color(0xFF2F8FD0),
      scene: Scene.peaks,
      sceneColour: Color(0xFF6FB4E0),
    ),
    light,
  ];

  final String name;
  final Color list;
  final Color background;
  final Color text;

  /// Marks talking, mentions and the main button.
  final Color accent;
  final ListSide side;
  final Spacing spacing;
  final Corners corners;
  final TextSize textSize;
  final Scene scene;

  /// The main colour of the [scene]. The app makes it weaker where text would be hard to
  /// read on it.
  final Color sceneColour;

  /// A picture of someone's own in place of a [scene].
  final ThemePicture? picture;

  /// Whether the background is light, by the same measure as the app's buttons.
  bool get isLight {
    final light = background.computeLuminance() + 0.05;
    return light * light > 0.15;
  }

  /// Whether there is anything behind the messages.
  bool get hasBackdrop => scene != Scene.none || picture != null;

  /// A [scene] takes the place of a picture, and the other way round.
  Look copyWith({
    String? name,
    Color? list,
    Color? background,
    Color? text,
    Color? accent,
    ListSide? side,
    Spacing? spacing,
    Corners? corners,
    TextSize? textSize,
    Scene? scene,
    Color? sceneColour,
    ThemePicture? picture,
  }) => Look(
    name: name ?? this.name,
    list: list ?? this.list,
    background: background ?? this.background,
    text: text ?? this.text,
    accent: accent ?? this.accent,
    side: side ?? this.side,
    spacing: spacing ?? this.spacing,
    corners: corners ?? this.corners,
    textSize: textSize ?? this.textSize,
    scene: picture != null ? Scene.none : scene ?? this.scene,
    sceneColour: sceneColour ?? this.sceneColour,
    picture: picture ?? (scene == null ? this.picture : null),
  );

  List<Object?> get _choices => [
    name,
    list,
    background,
    text,
    accent,
    side,
    spacing,
    corners,
    textSize,
    scene,
    sceneColour,
    picture,
  ];

  @override
  bool operator ==(Object other) =>
      other is Look && listEquals(other._choices, _choices);

  @override
  int get hashCode => Object.hashAll(_choices);
}
