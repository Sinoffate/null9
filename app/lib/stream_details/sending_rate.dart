import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../call/stream_details.dart';
import '../screens/parts.dart';
import '../theme/palette.dart';
import 'detail_parts.dart';

/// How much of what this person shares or streams goes out now, for the panel of it. Nothing
/// while nobody watches, because then nothing goes out. Nothing
/// either in a low window or on a phone with large text, which have no room to spare. The
/// details have it there. It brings the gap below it along, because it can be empty.
class SendingRate extends StatefulWidget {
  const SendingRate({super.key, required this.measure, required this.gap});

  /// Runs when this comes into view, and again when the app does. Null where it can't be
  /// measured.
  final Stream<StreamDetails?>? Function() measure;
  final double gap;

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

  bool get _hasRoom =>
      MediaQuery.sizeOf(context).height >= 640 &&
      (Theme.of(context).platform != TargetPlatform.android ||
          !hasLargeText(context));

  @override
  Widget build(BuildContext context) => switch (_details) {
    StreamDetails(:final kbps?, :final goalKbps) when _hasRoom => Padding(
      padding: EdgeInsets.only(bottom: widget.gap),
      child: Text(
        'Sending ${dataOfInWords(kbps, goalKbps)}',
        style: TextStyle(
          fontSize: 14,
          color: context.palette.listMuted,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    ),
    _ => const SizedBox.shrink(),
  };
}
