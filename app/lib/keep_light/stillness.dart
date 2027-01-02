import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';

/// Lets everything that Flutter itself moves, such as a page that comes in, arrive almost at
/// once while [isLight]. It does the same when the system asks for less motion.
mixin LightAnimations on SemanticsBinding {
  /// Set by [Stillness].
  static bool isLight = false;

  @override
  bool get disableAnimations => isLight || super.disableAnimations;
}

/// The binding of the app.
class Null9Binding extends WidgetsFlutterBinding with LightAnimations {
  /// Once, at the start of the app.
  static void ensureInitialized() {
    // A test that runs the whole app brings its own. This is always null in a release, where
    // nothing else can be first.
    if (BindingBase.debugBindingType() == null) Null9Binding();
  }
}

/// Makes everything in [child] stand still while [isLight], as if the system asked for less
/// motion. Each part that moves looks at [MediaQuery.disableAnimationsOf] for that.
class Stillness extends StatefulWidget {
  const Stillness({super.key, required this.isLight, required this.child});

  final bool isLight;
  final Widget child;

  @override
  State<Stillness> createState() => _StillnessState();
}

class _StillnessState extends State<Stillness> {
  /// These belong to Flutter, and are no widgets that could look at anything.
  static void _set({required bool isLight}) {
    LightAnimations.isLight = isLight;
    // A cursor that does not blink. Each blink draws the whole window again.
    EditableText.debugDeterministicCursor = isLight;
  }

  @override
  void initState() {
    super.initState();
    _set(isLight: widget.isLight);
  }

  @override
  void didUpdateWidget(Stillness old) {
    super.didUpdateWidget(old);
    if (old.isLight != widget.isLight) _set(isLight: widget.isLight);
  }

  @override
  void dispose() {
    _set(isLight: false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(
        disableAnimations: widget.isLight || media.disableAnimations,
      ),
      child: widget.child,
    );
  }
}
