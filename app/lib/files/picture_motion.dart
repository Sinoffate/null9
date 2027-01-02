import 'package:material_ui/material_ui.dart';

import '../profiles/person_picture.dart';
import 'file_settings.dart';

/// Lets the pictures below it move only while the person is in the app, and as their settings
/// and system allow. Each can also be held still, or be set moving in spite of those. Where
/// the app stays light, it then plays once.
class PictureMotionControl extends StatefulWidget {
  const PictureMotionControl({super.key, required this.builder});

  /// Gets the button for this, to show on a picture that turns out to move.
  final Widget Function(BuildContext context, Widget button) builder;

  /// Tells the nearest one above [context] that a picture with [of] frames shows its [frame]
  /// now, so that it can end once it played to the end.
  static void sawFrame(BuildContext context, int? frame, {required int of}) =>
      context.findAncestorStateOfType<_PictureMotionControlState>()?._sawFrame(
        frame,
        of,
      );

  @override
  State<PictureMotionControl> createState() => _PictureMotionControlState();
}

class _PictureMotionControlState extends State<PictureMotionControl>
    with WidgetsBindingObserver {
  /// What the person chose for this one.
  bool? _chosen;

  /// Whether it goes back to standing still at its end.
  bool _playsOnce = false;

  /// The frame that it began with then.
  int? _first;

  void _press({required bool moves, required bool isLight}) => setState(() {
    _chosen = !moves;
    _playsOnce = !moves && isLight;
    _first = null;
  });

  void _sawFrame(int? frame, int frames) {
    if (!_playsOnce || frame == null || frames < 2) return;
    final first = _first;
    // It counts from the start again when the picture is opened anew.
    if (first == null || frame < first) {
      _first = frame;
    } else if (frame - first >= frames) {
      _playsOnce = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _chosen = null);
      });
    }
  }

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
    final isLight = FileSettings.of(context)?.keepsLight ?? false;
    final button = IconButton(
      tooltip: moves
          ? 'Hold still'
          : isLight
          ? 'Play it once'
          : 'Let it move',
      style: IconButton.styleFrom(
        backgroundColor: Colors.black54,
        foregroundColor: Colors.white,
        minimumSize: const Size.square(32),
        padding: EdgeInsets.zero,
      ),
      icon: Icon(moves ? Icons.pause : Icons.play_arrow, size: 20),
      onPressed: () => _press(moves: moves, isLight: isLight),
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
