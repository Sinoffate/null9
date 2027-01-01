import 'package:material_ui/material_ui.dart';

import '../interfaces/scene_theme.dart';
import '../theme/palette.dart';

/// Gives [child] the colours for the dark ground of signs, on a channel list that is neither
/// dark nor light enough for the colours that the person picked. Changes nothing elsewhere.
class OnSignGround extends StatelessWidget {
  const OnSignGround({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return palette.needsSignGround
        ? Theme(data: SceneTheme.themeOf(palette.onSignGround), child: child)
        : child;
  }
}

/// The same, and draws that ground around [child].
class SignGround extends StatelessWidget {
  const SignGround({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    if (!palette.needsSignGround) return child;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.onSignGround.list,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
        child: OnSignGround(child: child),
      ),
    );
  }
}
