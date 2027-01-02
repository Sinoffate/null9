import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../permissions/parts.dart' show Muted;
import '../screens/call_places.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'counter_words.dart';

/// Has the person choose where [counter] stands on their own [stream].
Future<void> showOnMyStream(
  BuildContext context, {
  required Session session,
  required Message stream,
  required Counter counter,
}) => showCallWindow<void>(
  context,
  _StreamWindow(session: session, stream: stream, counter: counter),
);

class _StreamWindow extends StatefulWidget {
  const _StreamWindow({
    required this.session,
    required this.stream,
    required this.counter,
  });

  final Session session;
  final Message stream;
  final Counter counter;

  @override
  State<_StreamWindow> createState() => _StreamWindowState();
}

class _StreamWindowState extends State<_StreamWindow> {
  late CounterCorner _corner =
      widget.stream.streamCounter?.corner ?? CounterCorner.topRight;
  bool _isBusy = false;
  String? _problem;

  Future<void> _show() async {
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      await widget.session.showCounterOn(
        widget.stream,
        widget.counter,
        _corner,
      );
      if (mounted) Navigator.pop(context);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _problem = counterProblem(error, what: 'Not shown');
      });
    }
  }

  Widget _place(CounterCorner corner, String name) {
    final palette = context.palette;
    final isChosen = corner == _corner;
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: isChosen,
      child: IconButton(
        tooltip: name,
        style: IconButton.styleFrom(
          fixedSize: const Size(64, 40),
          foregroundColor: isChosen ? palette.onAccent : Colors.white,
          backgroundColor: isChosen ? palette.accent : null,
          side: isChosen ? null : const BorderSide(color: Colors.white54),
          shape: RoundedRectangleBorder(borderRadius: palette.corners),
        ),
        icon: isChosen
            ? const Icon(Icons.check, size: 18)
            : const SizedBox.shrink(),
        onPressed: () => setState(() => _corner = corner),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    Widget row(List<Widget> places) => Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: places,
    );
    return CallWindow(
      title: 'Show ${counterName(context, widget.counter)} on my stream',
      close: 'Cancel',
      width: 430,
      actions: [
        FilledButton(
          onPressed: _isBusy ? null : _show,
          child: const Text('Show it'),
        ),
      ],
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Container(
            width: 240,
            height: 135,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0xFF1B2040),
              borderRadius: context.palette.corners,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                row([
                  _place(CounterCorner.topLeft, 'Top left'),
                  _place(CounterCorner.topRight, 'Top right'),
                ]),
                row([
                  _place(CounterCorner.bottomLeft, 'Bottom left'),
                  _place(CounterCorner.bottomRight, 'Bottom right'),
                ]),
              ],
            ),
          ),
        ),
        const Muted(
          'Everyone who watches sees it at this corner. Each person can hide it.',
        ),
        if (_problem case final problem?) Problem(problem),
      ],
    );
  }
}
