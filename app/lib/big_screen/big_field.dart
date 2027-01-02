import 'dart:ui' show FlutterView;

import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import 'pick.dart';

/// Something to fill in with the keyboard of a TV. It is selected like a button first, so that
/// the keyboard opens only for whoever presses "select".
class BigField extends StatefulWidget {
  const BigField({
    super.key,
    required this.label,
    required this.controller,
    required this.onDone,
    this.onWriting,
    this.focusNode,
    this.isFirst = false,
    this.isSecret = false,
    this.isExact = false,
    this.isEnabled = true,
    this.writesAtOnce = false,
    this.keyboardType,
    this.autofillHints,
  });

  final String label;
  final TextEditingController controller;

  /// Called when the person says on the keyboard that they are done.
  final VoidCallback onDone;

  /// Called when the keyboard opens for this field, and when that is over.
  final ValueChanged<bool>? onWriting;
  final FocusNode? focusNode;
  final bool isFirst;

  /// Afterwards it shows neither what was typed nor how long it is.
  final bool isSecret;

  /// Whether the keyboard neither corrects nor learns what is typed.
  final bool isExact;
  final bool isEnabled;

  /// Whether the keyboard opens without a press.
  final bool writesAtOnce;
  final TextInputType? keyboardType;
  final List<String>? autofillHints;

  @override
  State<BigField> createState() => BigFieldState();
}

class BigFieldState extends State<BigField> with WidgetsBindingObserver {
  late final _ownNode = FocusNode();
  final _text = FocusNode();
  FocusNode get _pick => widget.focusNode ?? _ownNode;

  var _isWriting = false;
  var _hadKeyboard = false;
  late FlutterView _view;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _text.addListener(_onFocus);
    if (widget.writesAtOnce) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _write();
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _text.dispose();
    _ownNode.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _view = View.of(context);
  }

  /// "Back" closes the keyboard, and says so to nobody.
  @override
  void didChangeMetrics() {
    final hasKeyboard = _view.viewInsets.bottom > 0;
    if (_isWriting && _hadKeyboard && !hasKeyboard) stop();
    _hadKeyboard = hasKeyboard;
  }

  void _write() {
    if (!widget.isEnabled || _isWriting) return;
    setState(() => _isWriting = true);
    widget.onWriting?.call(true);
    _text.requestFocus();
  }

  /// Ends the writing. The field stays selected.
  void stop() {
    if (!_isWriting) return;
    _pick.requestFocus();
    _end();
  }

  void _end() {
    setState(() => _isWriting = false);
    widget.onWriting?.call(false);
  }

  /// The selection can also be moved away while the keyboard is open.
  void _onFocus() {
    if (_isWriting && !_text.hasFocus && _wasIn) _end();
    _wasIn = _text.hasFocus;
  }

  var _wasIn = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final text = widget.controller.text;
        final shown = text.isEmpty
            ? 'Press to type'
            : widget.isSecret
            ? '••••••••'
            : text;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            ExcludeSemantics(
              child: Text(widget.label, style: const TextStyle(fontSize: 20)),
            ),
            Stack(
              fit: StackFit.passthrough,
              children: [
                Pick(
                  label: widget.label,
                  value: text.isEmpty
                      ? 'Empty'
                      : widget.isSecret
                      ? 'Filled in'
                      : text,
                  hint: 'Type',
                  focusNode: _pick,
                  isFirst: widget.isFirst,
                  minHeight: 66,
                  onSelect: widget.isEnabled ? _write : null,
                  child: Text(
                    _isWriting ? '' : shown,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 24),
                  ),
                ),
                if (_isWriting)
                  Positioned.fill(
                    child: Container(
                      alignment: Alignment.centerLeft,
                      padding: const EdgeInsets.symmetric(horizontal: 22),
                      decoration: BoxDecoration(
                        color: palette.text,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Semantics(
                        label: widget.label,
                        child: TextField(
                          controller: widget.controller,
                          focusNode: _text,
                          obscureText: widget.isSecret,
                          autocorrect: !widget.isExact,
                          enableSuggestions: !widget.isExact,
                          enableIMEPersonalizedLearning: !widget.isExact,
                          keyboardType: widget.keyboardType,
                          autofillHints: widget.autofillHints,
                          textInputAction: TextInputAction.done,
                          cursorColor: palette.main,
                          style: TextStyle(fontSize: 24, color: palette.main),
                          decoration: const InputDecoration(
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            filled: false,
                            isCollapsed: true,
                          ),
                          // Otherwise Flutter takes the selection away.
                          onEditingComplete: () {},
                          onSubmitted: (_) {
                            stop();
                            widget.onDone();
                          },
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}
