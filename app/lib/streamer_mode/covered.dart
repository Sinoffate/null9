import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import 'streamer_mode.dart';

/// Shows [child], or while streamer mode hides details, a box that says so and can show it
/// after all.
class Covered extends StatefulWidget {
  const Covered({super.key, required this.what, required this.child});

  /// What is hidden, such as "Your invite".
  final String what;
  final Widget child;

  @override
  State<Covered> createState() => _CoveredState();
}

class _CoveredState extends State<Covered> {
  bool _isShown = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The next stream starts with everything hidden again.
    if (!StreamerScope.hidesDetails(context)) _isShown = false;
  }

  @override
  void didUpdateWidget(Covered old) {
    super.didUpdateWidget(old);
    // Something new, such as another invite, was not agreed to.
    if (old.child.key != widget.child.key) _isShown = false;
  }

  @override
  Widget build(BuildContext context) {
    if (_isShown || !StreamerScope.hidesDetails(context)) return widget.child;
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        border: Border.all(color: palette.line),
        borderRadius: palette.corners,
      ),
      child: Wrap(
        spacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Icon(Icons.visibility_off_outlined, size: 20, color: palette.muted),
          Text('${widget.what}: hidden by streamer mode'),
          TextButton(
            onPressed: () => setState(() => _isShown = true),
            child: const Text('Show anyway'),
          ),
        ],
      ),
    );
  }
}
