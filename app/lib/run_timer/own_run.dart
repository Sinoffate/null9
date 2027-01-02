import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/call_places.dart';
import '../screens/parts.dart';
import '../stream_windows/stream_windows.dart';
import '../theme/palette.dart';
import 'open_run.dart';
import 'post_run.dart';
import 'run_card.dart';
import 'run_clock.dart';
import 'run_setup.dart';
import 'run_text.dart';
import 'run_window.dart';

/// Shows the timer that the person has open, or sets one up. Needs [CallPlaces].
Future<void> showRunTimer(BuildContext context) async {
  final open = CallPlaces.of(context).openRun!;
  if (open.timer == null) {
    await showRunSetup(context);
    // The page shows it by then, if it has room.
    await WidgetsBinding.instance.endOfFrame;
    if (open.timer == null || open.hasCardOnPage || !context.mounted) return;
  }
  await showCallWindow<void>(context, const _RunPage());
}

/// The [RunCard] of this person, with all that it leads to. Needs [CallPlaces].
class OwnRun extends StatelessWidget {
  const OwnRun({super.key, this.isPhone = false, this.rows = 6});

  final bool isPhone;
  final int rows;

  Future<void> _openWindow(BuildContext context, OpenRun open) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await StreamWindows.maybeOf(context)!.open(RunSource(open));
    } on PlatformException {
      messenger.showSnackBar(
        const SnackBar(content: Text("The window couldn't be opened")),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final places = CallPlaces.of(context);
    final session = places.session;
    final open = places.openRun!;
    final windows = StreamWindows.maybeOf(context);
    final channels = channelsForRuns(session);
    return RunCard(
      open: open,
      isPhone: isPhone,
      rows: rows,
      onChange: () => unawaited(showRunSetup(context)),
      onPost: channels.isEmpty
          ? null
          : () {
              final timer = open.timer!;
              unawaited(
                showDialog<void>(
                  context: context,
                  builder: (_) => PostRunDialog(
                    session: session,
                    message: runAsMessage(timer.run, timer.times),
                    channels: channels,
                  ),
                ),
              );
            },
      onWindow:
          windows == null ||
              !windows.isSupported ||
              windows.isOpen(RunSource(open))
          ? null
          : () => unawaited(_openWindow(context, open)),
    );
  }
}

/// The timer in a window, for where the page of the call has no room for it. It closes with
/// the timer.
class _RunPage extends StatefulWidget {
  const _RunPage();

  @override
  State<_RunPage> createState() => _RunPageState();
}

class _RunPageState extends State<_RunPage> {
  late final OpenRun _open = CallPlaces.of(context).openRun!;

  @override
  void initState() {
    super.initState();
    _open.addListener(_onOpen);
  }

  @override
  void dispose() {
    _open.removeListener(_onOpen);
    super.dispose();
  }

  void _onOpen() {
    if (_open.timer != null || !mounted) return;
    if (ModalRoute.of(context) case final route? when route.isActive) {
      Navigator.of(context).removeRoute(route);
    }
  }

  @override
  Widget build(BuildContext context) => CallWindow(
    title: 'Run timer',
    children: [OwnRun(isPhone: MediaQuery.sizeOf(context).width < phoneWidth)],
  );
}

/// Says in one line how long the run goes on, and opens it. Empty while no timer is open.
/// Needs [CallPlaces].
class RunSign extends StatelessWidget {
  const RunSign({super.key, required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    final open = CallPlaces.of(context).openRun;
    if (open == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: open,
      builder: (context, _) {
        final timer = open.timer;
        if (timer == null) return const SizedBox.shrink();
        final style = TextStyle(fontSize: 14, color: color);
        return Tooltip(
          message: 'Show the run timer',
          child: InkWell(
            borderRadius: context.palette.corners,
            onTap: () => unawaited(showRunTimer(context)),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: [
                  Icon(runIcon, size: 16, color: color),
                  Flexible(
                    child: Text(
                      timer.run.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: style.copyWith(fontWeight: FontWeight.bold),
                    ),
                  ),
                  RunClock(
                    timer: timer,
                    step: const Duration(seconds: 1),
                    builder: (_, time) {
                      final text = runTime(time);
                      return Text(
                        text.substring(0, text.length - 2),
                        semanticsLabel: runTimeInWords(time),
                        style: style,
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
