import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../permissions/parts.dart' show Muted;
import '../permissions/ranks.dart';
import '../permissions/timeouts.dart';
import '../state/session.dart';
import '../state/slow_wait.dart';
import '../theme/palette.dart';
import 'parts.dart';

/// Such as "24 seconds", and above a minute "3 minutes".
String leftText(int seconds) => seconds > 60
    ? unitText((seconds / 60).ceil(), 'minute')
    : unitText(seconds, 'second');

/// Says at the top of [channel] that it has slow mode. Whoever may set it can press on it.
/// Null for a channel without.
Widget? slowModeSign(
  Session session,
  Channel channel, {
  required VoidCallback onPressed,
}) {
  final seconds = channel.slowModeSeconds ?? 0;
  if (!session.triesNext || seconds == 0) return null;
  return _Sign(
    text: 'Slow mode, ${secondsText(seconds)}',
    isSlowed: !channel.may('manage_messages'),
    onPressed: session.maySlow(channel) ? onPressed : null,
  );
}

class _Sign extends StatelessWidget {
  const _Sign({
    required this.text,
    required this.isSlowed,
    required this.onPressed,
  });

  final String text;
  final bool isSlowed;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    // The top is turned around in the command line.
    final palette = context.palette;
    final colour = palette.hasLines ? palette.main : palette.muted;
    Widget sign = Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        Icon(Icons.schedule, size: 16, color: colour),
        Flexible(
          child: Text(text, style: TextStyle(fontSize: 14, color: colour)),
        ),
      ],
    );
    if (onPressed case final onPressed?) {
      sign = Semantics(
        button: true,
        child: InkWell(
          onTap: onPressed,
          borderRadius: palette.corners,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: Theme.of(context).platform == TargetPlatform.android
                  ? 48
                  : 32,
            ),
            child: sign,
          ),
        ),
      );
    }
    return isSlowed
        ? sign
        : Tooltip(message: 'You are not slowed', child: sign);
  }
}

/// Says above the message box how long the wait still is. Takes no room without one.
///
/// A screen reader hears it once when it starts, and again when it is over.
class SlowLine extends StatefulWidget {
  const SlowLine({
    super.key,
    required this.wait,
    required this.hasDraft,
    this.padding = const EdgeInsets.only(left: 4, bottom: 6),
  });

  final SlowWait wait;

  /// Whether something is written already.
  final bool hasDraft;
  final EdgeInsets padding;

  @override
  State<SlowLine> createState() => _SlowLineState();
}

class _SlowLineState extends State<SlowLine> {
  int _round = -1;

  /// Null until the first wait.
  String? _spoken;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.wait,
    builder: (context, _) {
      final wait = widget.wait;
      if (!wait.isOn) {
        if (_spoken == null) return const SizedBox.shrink();
        _spoken = 'You can send again';
        return Semantics(
          container: true,
          liveRegion: true,
          label: _spoken,
          child: const SizedBox(width: 1, height: 1),
        );
      }
      final left = leftText(wait.left);
      if (_round != wait.round) {
        _round = wait.round;
        _spoken = 'Slow mode. You can send the next message in $left.';
      }
      final palette = context.palette;
      return Semantics(
        container: true,
        liveRegion: true,
        label: _spoken,
        child: ExcludeSemantics(
          child: Padding(
            padding: widget.padding,
            child: Row(
              spacing: 8,
              children: [
                Icon(Icons.schedule, size: 16, color: palette.text),
                Expanded(
                  child: Text(
                    'Slow mode. You can send '
                    '${widget.hasDraft ? 'this' : 'the next message'} in $left.',
                    style: const TextStyle(fontSize: 14),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Takes the place of the button to send during the wait, and shows how long that still is.
class SlowSend extends StatelessWidget {
  const SlowSend({super.key, required this.wait});

  final SlowWait wait;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final left = wait.left;
    final isShort = left <= 60;
    final number = Text(
      isShort ? '$left' : '${(left / 60).ceil()} m',
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.bold,
        color: palette.text,
      ),
    );
    return Semantics(
      container: true,
      button: true,
      enabled: false,
      label: 'Send',
      child: ExcludeSemantics(
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 40),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: isShort
                ? SizedBox.square(
                    dimension: MediaQuery.textScalerOf(context)
                        .scale(30)
                        .clamp(30, 44),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        CircularProgressIndicator(
                          strokeWidth: 3,
                          color: palette.accent,
                          backgroundColor: palette.line,
                          value: MediaQuery.disableAnimationsOf(context)
                              ? 1
                              : (left / wait.every).clamp(0, 1),
                        ),
                        Padding(
                          padding: const EdgeInsets.all(5),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: number,
                          ),
                        ),
                      ],
                    ),
                  )
                : Padding(
                    padding: const EdgeInsets.only(left: 4, right: 12),
                    child: MediaQuery.withClampedTextScaling(
                      maxScaleFactor: 1.5,
                      child: number,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

const _least = 5;
const _most = 6 * 60 * 60;
const _times = [0, 5, 10, 30, 60, 5 * 60, 15 * 60, 60 * 60, _most];
const _other = -1;

/// Chooses how long each person waits between two messages.
class SlowModePicker extends StatefulWidget {
  const SlowModePicker({
    super.key,
    required this.seconds,
    required this.mayChange,
    required this.onChanged,
  });

  /// As it is on the server.
  final int seconds;

  /// Whether this person may set it. Others see what it is.
  final bool mayChange;

  /// Hears null while what is typed is no time that the server takes.
  final ValueChanged<int?> onChanged;

  static const problem =
      'Type a number of seconds from $_least to $_most (6 hours).';

  @override
  State<SlowModePicker> createState() => _SlowModePickerState();
}

class _SlowModePickerState extends State<SlowModePicker> {
  final _typed = TextEditingController();
  bool _isOther = false;

  static String _name(int seconds) => switch (seconds) {
    _other => 'Other…',
    0 => 'Off',
    _ => secondsText(seconds),
  };

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  void _read() => widget.onChanged(switch (int.tryParse(_typed.text.trim())) {
    final seconds? when seconds >= _least && seconds <= _most => seconds,
    _ => null,
  });

  @override
  Widget build(BuildContext context) {
    if (!widget.mayChange) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Slow mode', style: TextStyle(fontSize: 15)),
          Text(_name(widget.seconds)),
          const Muted('Setting it takes the permission "Delete messages".'),
        ],
      );
    }
    // Someone may have typed one that is not on the list.
    final times = {..._times, widget.seconds}.toList()..sort();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        DropdownButtonFormField<int>(
          initialValue: widget.seconds,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Slow mode'),
          items: [
            for (final seconds in [...times, _other])
              DropdownMenuItem(value: seconds, child: Text(_name(seconds))),
          ],
          onChanged: (seconds) {
            setState(() => _isOther = seconds == _other);
            _isOther ? _read() : widget.onChanged(seconds);
          },
        ),
        if (_isOther)
          LabelledField(
            label: 'Seconds between messages',
            controller: _typed,
            autofocus: true,
            keyboardType: TextInputType.number,
            onChanged: (_) => _read(),
          ),
        const Muted(
          'Each person can send one message, reply or file in this time. People '
          'who may delete messages here are not slowed.',
        ),
      ],
    );
  }
}
