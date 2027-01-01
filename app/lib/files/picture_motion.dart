import 'package:material_ui/material_ui.dart';

import '../profiles/person_picture.dart';

/// Lets the pictures below it move only while the person is in the app, and as their settings
/// and system allow. Each can also be held still, or be set moving in spite of those.
class PictureMotionControl extends StatefulWidget {
  const PictureMotionControl({super.key, required this.builder});

  /// Gets the button for this, to show on a picture that turns out to move.
  final Widget Function(BuildContext context, Widget button) builder;

  @override
  State<PictureMotionControl> createState() => _PictureMotionControlState();
}

class _PictureMotionControlState extends State<PictureMotionControl>
    with WidgetsBindingObserver {
  /// What the person chose for this one.
  bool? _chosen;
  late bool _isInFront = _look(WidgetsBinding.instance.lifecycleState);

  static bool _look(AppLifecycleState? state) =>
      state == null || state == AppLifecycleState.resumed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_look(state) != _isInFront) setState(() => _isInFront = _look(state));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final allowed =
        ProfileScope.of(context)
            ?.moves(context, isPointedAt: false, isLarge: true) ??
        !MediaQuery.disableAnimationsOf(context);
    final moves = _chosen ?? allowed;
    final button = IconButton(
      tooltip: moves ? 'Hold still' : 'Let it move',
      style: IconButton.styleFrom(
        backgroundColor: Colors.black54,
        foregroundColor: Colors.white,
        minimumSize: const Size.square(32),
        padding: EdgeInsets.zero,
      ),
      icon: Icon(moves ? Icons.pause : Icons.play_arrow, size: 20),
      onPressed: () => setState(() => _chosen = !moves),
    );
    return MediaQuery(
      // An [Image] holds still by itself where the system asks for that.
      data: MediaQuery.of(context).copyWith(disableAnimations: !moves),
      child: TickerMode(
        enabled: moves && _isInFront,
        child: Builder(builder: (context) => widget.builder(context, button)),
      ),
    );
  }
}
