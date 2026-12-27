import 'dart:ui';

import 'package:flutter/foundation.dart';

enum ListSide { left, right }

enum Spacing { roomy, compact }

enum Corners { round, square }

enum TextSize { small, medium, large }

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
  });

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
  );

  List<Object> get _choices => [
    name,
    list,
    background,
    text,
    accent,
    side,
    spacing,
    corners,
    textSize,
  ];

  @override
  bool operator ==(Object other) =>
      other is Look && listEquals(other._choices, _choices);

  @override
  int get hashCode => Object.hashAll(_choices);
}
