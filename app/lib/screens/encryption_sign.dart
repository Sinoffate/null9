import 'package:material_ui/material_ui.dart';

import '../big_screen/big_screen.dart';
import '../call/call_service.dart';
import '../call/encryption_status.dart';
import '../theme/palette.dart';
import '../theme/sign_shapes.dart';

/// A short line in the call panel that opens something.
class SignButton extends StatefulWidget {
  const SignButton({
    super.key,
    required this.icon,
    required this.text,
    required this.colour,
    required this.onTap,
  });

  final Widget icon;
  final String text;
  final Color colour;
  final VoidCallback onTap;

  @override
  State<SignButton> createState() => _SignButtonState();
}

class _SignButtonState extends State<SignButton> {
  var _isSelected = false;

  @override
  Widget build(BuildContext context) {
    final isTouch = Theme.of(context).platform == TargetPlatform.android;
    final palette = context.palette;
    // Only the big screen fills what is selected.
    final isFilled =
        _isSelected && (BigScreen.maybeOf(context)?.isShown ?? false);
    final ink = isFilled ? palette.main : widget.colour;
    return Semantics(
      button: true,
      child: InkWell(
        borderRadius: palette.corners,
        onTap: widget.onTap,
        onFocusChange: (isSelected) => setState(() => _isSelected = isSelected),
        child: Ink(
          color: isFilled ? palette.text : null,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: isTouch ? 48 : 28),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [
                if (isFilled)
                  ColorFiltered(
                    colorFilter: ColorFilter.mode(ink, BlendMode.srcIn),
                    child: widget.icon,
                  )
                else
                  widget.icon,
                Flexible(
                  child: Text(
                    widget.text,
                    style: TextStyle(fontSize: 14, color: ink),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// How far the app is with checking the encryption of the call. This says nothing about who
/// the others are.
class EncryptionSign extends StatefulWidget {
  const EncryptionSign({
    super.key,
    required this.state,
    required this.onTap,
    this.isSmall = false,
  });

  final CallState state;
  final VoidCallback onTap;

  /// Whether there is only room for its icon, which can't be pressed.
  final bool isSmall;

  @override
  State<EncryptionSign> createState() => _EncryptionSignState();
}

class _EncryptionSignState extends State<EncryptionSign> {
  /// Whether a screen reader has said that the call is encrypted. Once is enough, and
  /// problems have messages of their own.
  late bool _wasSaid = _step == EncryptionStep.encrypted;

  EncryptionStep get _step => EncryptionStatus.of(widget.state).step;

  @override
  void didUpdateWidget(EncryptionSign old) {
    super.didUpdateWidget(old);
    if (_step == EncryptionStep.joining) {
      _wasSaid = false;
    } else if (EncryptionStatus.of(old.state).step ==
        EncryptionStep.encrypted) {
      _wasSaid = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final status = EncryptionStatus.of(widget.state);
    final hasShapes = SignShapes.hasSecondIn(context);
    final (icon, colour) = switch (status.step) {
      EncryptionStep.joining ||
      EncryptionStep.checking => (null, palette.listText),
      EncryptionStep.reconnecting => (
        hasShapes ? Icons.sync_problem_outlined : Icons.warning_amber_rounded,
        palette.listAccent,
      ),
      EncryptionStep.testKey => (
        hasShapes ? Icons.key_off_outlined : Icons.warning_amber_rounded,
        palette.listAccent,
      ),
      EncryptionStep.failing => (
        Icons.warning_amber_rounded,
        palette.listDanger,
      ),
      EncryptionStep.waiting || EncryptionStep.ready => (
        hasShapes ? Icons.lock_clock_outlined : Icons.lock_outline,
        palette.listMuted,
      ),
      EncryptionStep.encrypted => (Icons.lock_outline, palette.listText),
    };
    Widget drawn(double size) => icon == null
        ? CheckingRing(colour: colour, size: size)
        : Icon(icon, size: size, color: colour);
    if (widget.isSmall) {
      return Semantics(
        container: true,
        liveRegion: !_wasSaid,
        label: status.words,
        child: drawn(18),
      );
    }
    return Semantics(
      liveRegion: !_wasSaid,
      child: SignButton(
        icon: drawn(16),
        text: status.words,
        colour: colour,
        onTap: widget.onTap,
      ),
    );
  }
}

/// Turns while something is being checked, unless the person wants less motion.
class CheckingRing extends StatelessWidget {
  const CheckingRing({super.key, required this.colour, required this.size});

  final Color colour;
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox.square(
      dimension: size,
      child: Padding(
        padding: EdgeInsets.all(size / 12),
        child: CircularProgressIndicator(
          value: MediaQuery.disableAnimationsOf(context) ? 0.75 : null,
          strokeWidth: size / 9,
          color: colour,
        ),
      ),
    ),
  );
}
