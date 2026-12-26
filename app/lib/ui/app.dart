import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import 'call_screen.dart';
import 'join_screen.dart';

/// The step 2 test client. The real screens come with the design.
class Null9App extends StatelessWidget {
  const Null9App({super.key, required this.calls});

  final CallService calls;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Null9',
      theme: ThemeData(brightness: Brightness.dark),
      home: ValueListenableBuilder(
        valueListenable: calls.state,
        builder: (context, state, _) => switch (state.phase) {
          CallPhase.idle ||
          CallPhase.joining => JoinScreen(calls: calls, state: state),
          CallPhase.inCall ||
          CallPhase.reconnecting => CallScreen(calls: calls, state: state),
        },
      ),
    );
  }
}
