import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../direct/secret_clipboard.dart';
import '../theme/palette.dart';
import 'giveaway_words.dart';

/// A game key, covered until the person wants to see it. It is never part of a selection,
/// and a screen reader says it only then too.
class ShownKey extends StatefulWidget {
  const ShownKey(this.text, {super.key});

  final String text;

  @override
  State<ShownKey> createState() => _ShownKeyState();
}

class _ShownKeyState extends State<ShownKey> {
  bool _isShown = false;

  Future<void> _copy() async {
    final messenger = ScaffoldMessenger.of(context);
    String said;
    try {
      await copySecret(widget.text);
      said = 'Key copied';
    } on PlatformException {
      said = 'The key could not be copied.';
    }
    messenger
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(said)));
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return SelectionContainer.disabled(
      child: Container(
        padding: const EdgeInsetsDirectional.only(start: 14, end: 4),
        decoration: BoxDecoration(
          border: Border.all(color: palette.muted),
          borderRadius: palette.corners,
        ),
        child: Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  _isShown ? widget.text : coveredKey(widget.text),
                  semanticsLabel: _isShown ? null : 'The key is covered',
                  style: const TextStyle(
                    fontFamily: Palette.codeFont,
                    fontSize: 16,
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: _isShown ? 'Cover the key' : 'Show the key',
              onPressed: () => setState(() => _isShown = !_isShown),
              icon: Icon(
                _isShown
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
                size: 20,
              ),
            ),
            IconButton(
              tooltip: 'Copy the key',
              onPressed: () => unawaited(_copy()),
              icon: const Icon(Icons.copy_outlined, size: 20),
            ),
          ],
        ),
      ),
    );
  }
}

/// Where someone types a key. It is covered, and no keyboard or system learns it.
class KeyField extends StatefulWidget {
  const KeyField({
    super.key,
    required this.controller,
    required this.label,
    this.focusNode,
    this.isOn = true,
    this.onChanged,
  });

  final TextEditingController controller;
  final String label;
  final FocusNode? focusNode;
  final bool isOn;
  final VoidCallback? onChanged;

  @override
  State<KeyField> createState() => _KeyFieldState();
}

class _KeyFieldState extends State<KeyField> {
  bool _isShown = false;

  @override
  Widget build(BuildContext context) => Semantics(
    label: widget.label,
    child: TextField(
      controller: widget.controller,
      focusNode: widget.focusNode,
      enabled: widget.isOn,
      obscureText: !_isShown,
      enableSuggestions: false,
      autocorrect: false,
      enableIMEPersonalizedLearning: false,
      style: const TextStyle(fontFamily: Palette.codeFont, fontSize: 16),
      onChanged: (_) => widget.onChanged?.call(),
      decoration: InputDecoration(
        suffixIcon: IconButton(
          tooltip: _isShown ? 'Cover the key' : 'Show the key',
          iconSize: 20,
          icon: Icon(
            _isShown
                ? Icons.visibility_off_outlined
                : Icons.visibility_outlined,
          ),
          onPressed: () => setState(() => _isShown = !_isShown),
        ),
      ),
    ),
  );
}
