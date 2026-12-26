import 'package:material_ui/material_ui.dart';

import 'code_tokens.dart';

/// The colours and code font of a message, taken from the current theme.
class MessageColors {
  MessageColors._({
    required this.link,
    required this.mention,
    required this.muted,
    required this.line,
    required this.codeBackground,
    required this.text,
  });

  factory MessageColors.of(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return MessageColors._(
      link: scheme.primary,
      mention: scheme.tertiary,
      muted: scheme.onSurfaceVariant,
      line: scheme.outlineVariant,
      codeBackground: scheme.surfaceContainerHighest,
      text: scheme.onSurface,
    );
  }

  final Color link;
  final Color mention;
  final Color muted;
  final Color line;
  final Color codeBackground;
  final Color text;

  static const codeFont = TextStyle(
    fontFamily: 'monospace',
    fontFamilyFallback: ['Consolas', 'Roboto Mono', 'DejaVu Sans Mono'],
  );

  late final _code = {
    for (final MapEntry(:key, :value) in _codeHues.entries)
      key: readableOn(codeBackground, value),
  };

  Color code(CodeTokenKind kind) => _code[kind] ?? text;

  static const _codeHues = {
    CodeTokenKind.comment: Color(0xFF8A9A9C),
    CodeTokenKind.string: Color(0xFFA5D279),
    CodeTokenKind.number: Color(0xFFF0A36B),
    CodeTokenKind.keyword: Color(0xFFC9A2F2),
    CodeTokenKind.added: Color(0xFF7FD48F),
    CodeTokenKind.removed: Color(0xFFFF9A8F),
  };
}

/// Lightens or darkens [color] until text in it is readable on [background],
/// whatever theme someone made.
Color readableOn(Color background, Color color) {
  final towards = background.computeLuminance() < 0.18
      ? Colors.white
      : Colors.black;
  for (var step = 0; step < 20; step++) {
    final candidate = Color.lerp(color, towards, step / 20)!;
    if (contrast(background, candidate) >= 4.5) return candidate;
  }
  return towards;
}

/// The contrast ratio of the web accessibility guidelines, from 1 to 21.
double contrast(Color a, Color b) {
  final first = a.computeLuminance() + 0.05;
  final second = b.computeLuminance() + 0.05;
  return first > second ? first / second : second / first;
}
