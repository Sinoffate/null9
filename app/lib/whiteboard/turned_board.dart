import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/call_bar.dart';
import '../screens/call_places.dart';
import '../screens/hold_to_talk.dart';
import '../theme/palette.dart';
import 'board_page.dart';
import 'call_board.dart';

/// Turns a phone on its side and fills it with the whiteboard of the call.
Future<void> turnBoard(BuildContext context, CallBoard board) async {
  final places = CallPlaces.of(context);
  unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersive));
  unawaited(
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]),
  );
  try {
    await Navigator.of(context, rootNavigator: true).push(
      PageRouteBuilder<void>(
        pageBuilder: (_, _, _) => _TurnedBoard(board: board, places: places),
      ),
    );
  } finally {
    unawaited(SystemChrome.setPreferredOrientations(const []));
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
  }
}

class _TurnedBoard extends StatefulWidget {
  const _TurnedBoard({required this.board, required this.places});

  final CallBoard board;
  final CallPlaces places;

  @override
  State<_TurnedBoard> createState() => _TurnedBoardState();
}

class _TurnedBoardState extends State<_TurnedBoard> {
  late final _room = widget.board.room;
  bool _hasTools = true;

  @override
  void initState() {
    super.initState();
    widget.board.addListener(_check);
  }

  @override
  void dispose() {
    widget.board.removeListener(_check);
    super.dispose();
  }

  /// It closes with the board, and with the call.
  void _check() {
    if (_room == null || widget.board.room == _room) return;
    final route = ModalRoute.of(context);
    if (route?.isActive ?? false) Navigator.of(context).removeRoute(route!);
  }

  @override
  Widget build(BuildContext context) {
    final room = _room;
    if (room == null) return const SizedBox.shrink();
    return Scaffold(
      backgroundColor: context.palette.main,
      body: SafeArea(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: BoardPage(
                  room: room,
                  hasTools: _hasTools,
                  buttons: [
                    IconButton(
                      tooltip: _hasTools ? 'Hide the tools' : 'Show the tools',
                      icon: Icon(
                        _hasTools ? Icons.edit_off_outlined : Icons.edit,
                      ),
                      onPressed: () => setState(() => _hasTools = !_hasTools),
                    ),
                    IconButton(
                      tooltip: 'Leave full screen',
                      icon: const Icon(Icons.fullscreen_exit),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),
            ),
            _CallSide(places: widget.places),
          ],
        ),
      ),
    );
  }
}

/// The buttons of the call, one above the other, and whether others hear this person.
class _CallSide extends StatelessWidget {
  const _CallSide({required this.places});

  final CallPlaces places;

  @override
  Widget build(BuildContext context) {
    final CallPlaces(:session, :settings, :priority) = places;
    return ColoredBox(
      color: context.palette.list,
      child: SizedBox(
        width: 112,
        child: ListenableBuilder(
          listenable: Listenable.merge([
            session,
            session.calls.state,
            session.calls.cameras,
          ]),
          builder: (context, _) {
            final channel = session.callChannel;
            if (channel == null) return const SizedBox.shrink();
            final state = session.calls.state.value;
            final actions = CallActions(context, session, settings, priority);
            final controls = callControls(
              actions,
              session,
              channel,
              hasShare: false,
              // Only to turn it off.
              hasCamera: session.isCameraOn,
            );
            return Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: [
                    MicrophoneSign(voice: session.voice, state: state),
                    if (session.voice.usesButton)
                      TalkButton(
                        voice: session.voice,
                        state: state,
                        refusal: actions.maySpeak
                            ? null
                            : session.muteReason(channel),
                        height: 64,
                      ),
                    for (final control in controls) CallButton(control),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
