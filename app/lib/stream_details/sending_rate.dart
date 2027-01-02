import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../call/stream_details.dart';
import '../theme/palette.dart';
import 'detail_parts.dart';

/// How much of what this person shares or streams goes out now, for the panel of it. Nothing
/// while nobody watches, because then nothing goes out.
class SendingRate extends StatefulWidget {
  const SendingRate({super.key, required this.measure});

  /// Runs when this comes into view, and again when the app does. Null where it can't be
  /// measured.
  final Stream<StreamDetails?>? Function() measure;

  @override
  State<SendingRate> createState() => _SendingRateState();
}

class _SendingRateState extends State<SendingRate> {
  late final AppLifecycleListener _lifecycle;
  StreamSubscription<StreamDetails?>? _measuring;
  StreamDetails? _details;

  @override
  void initState() {
    super.initState();
    // Nobody sees it while the app is minimized, and a game needs the computer more.
    _lifecycle = AppLifecycleListener(onStateChange: _follow);
    _follow(WidgetsBinding.instance.lifecycleState);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    unawaited(_measuring?.cancel());
    super.dispose();
  }

  void _follow(AppLifecycleState? state) {
    final isHidden =
        state == AppLifecycleState.hidden || state == AppLifecycleState.paused;
    if (isHidden) {
      unawaited(_measuring?.cancel());
      _measuring = null;
    } else {
      _measuring ??= widget.measure()?.listen((details) {
        setState(() => _details = details);
      });
    }
  }

  @override
  Widget build(BuildContext context) => switch (_details) {
    StreamDetails(:final kbps?, :final goalKbps) => Text(
      'Sending ${dataOfInWords(kbps, goalKbps)}',
      style: TextStyle(
        fontSize: 14,
        color: context.palette.listMuted,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    ),
    _ => const SizedBox.shrink(),
  };
}
