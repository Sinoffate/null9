import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../theme/palette.dart';
import '../voice_input/voice_input.dart';
import '../voice_input/voice_settings.dart';
import 'parts.dart' show hasLargeText;

/// The large button that opens the microphone, on a device without keys to hold. Nothing
/// if the microphone opens when the person speaks.
class TalkButton extends StatelessWidget {
  const TalkButton({
    super.key,
    required this.voice,
    required this.state,
    required this.refusal,
    this.height = 88,
  });

  final VoiceInput voice;
  final CallState state;

  /// How high it is at least. Under 88 its words are smaller too.
  final double height;

  /// Why this person may not talk, or null if they may.
  final String? refusal;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: voice,
    builder: (context, _) {
      final settings = voice.settings;
      if (settings.mode != VoiceMode.pushToTalk) return const SizedBox.shrink();
      return _TalkButton(
        voice: voice,
        state: state,
        refusal:
            refusal ??
            state.microphoneProblem?.short ??
            (state.isMuted ? 'You are muted' : null),
        // Holding a button is hard with a screen reader.
        pressesOnce:
            settings.pressesOnce || MediaQuery.accessibleNavigationOf(context),
        height: height,
      );
    },
  );
}

/// Changes between the large button and opening when the person speaks.
class TalkModeSwitch extends StatelessWidget {
  const TalkModeSwitch({super.key, required this.voice});

  final VoiceInput voice;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: voice,
    builder: (context, _) {
      final settings = voice.settings;
      final usesButton = settings.mode == VoiceMode.pushToTalk;
      return OutlinedButton(
        style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
        onPressed: () => voice.change(
          settings.withMode(
            usesButton ? VoiceMode.voiceActivation : VoiceMode.pushToTalk,
          ),
        ),
        child: Text(
          usesButton
              ? 'Open my microphone when I speak'
              : 'Hold a button to talk',
        ),
      );
    },
  );
}

/// Opens the microphone while a finger is on it, or from one press to the next. It closes
/// whenever it is unsure, and then waits for a new touch.
class _TalkButton extends StatefulWidget {
  const _TalkButton({
    required this.voice,
    required this.state,
    required this.refusal,
    required this.pressesOnce,
    required this.height,
  });

  final VoiceInput voice;
  final CallState state;
  final String? refusal;
  final bool pressesOnce;
  final double height;

  bool get canTalk => refusal == null && state.phase == CallPhase.inCall;

  @override
  State<_TalkButton> createState() => _TalkButtonState();
}

class _TalkButtonState extends State<_TalkButton> {
  late final AppLifecycleListener _lifecycle;

  /// The finger that holds the button.
  int? _finger;

  /// Whether a press opened it, until the next one.
  var _isPressed = false;

  bool get _isOn => _finger != null || _isPressed;

  String get _closed => widget.pressesOnce ? 'Press to talk' : 'Hold to talk';
  String get _open => widget.pressesOnce || _isPressed
      ? 'Microphone open. Press to stop'
      : 'Others hear you';

  @override
  void initState() {
    super.initState();
    // Another app came to the front, or the screen locked.
    _lifecycle = AppLifecycleListener(
      onInactive: () {
        setState(_stop);
        // Also for a finger that lifted a moment ago.
        widget.voice.letGo();
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Something opened over the call.
    if (!(ModalRoute.isCurrentOf(context) ?? true)) _stop();
  }

  @override
  void didUpdateWidget(_TalkButton old) {
    super.didUpdateWidget(old);
    if (!widget.canTalk || widget.pressesOnce != old.pressesOnce) _stop();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _stop();
    super.dispose();
  }

  void _release() {
    _finger = null;
    _isPressed = false;
    widget.voice.hold(false);
  }

  /// Stops without the person asking for it.
  void _stop() {
    if (!_isOn) return;
    _finger = null;
    _isPressed = false;
    // This also runs while widgets are built, and closing the microphone changes some.
    scheduleMicrotask(widget.voice.letGo);
  }

  void _onDown(PointerDownEvent event) {
    if (!widget.canTalk || widget.pressesOnce || _finger != null) return;
    setState(() {
      _finger = event.pointer;
      // Takes over from a tool that pressed it, so that lifting the finger closes it.
      _isPressed = false;
    });
    widget.voice.hold(true);
  }

  void _onUp(PointerUpEvent event) {
    if (event.pointer == _finger) setState(_release);
  }

  void _onCancel(PointerCancelEvent event) {
    if (event.pointer == _finger) setState(_stop);
  }

  void _press() {
    if (_isOn) {
      setState(_release);
    } else {
      setState(() => _isPressed = true);
      widget.voice.hold(true);
    }
  }

  /// Above the keyboard, large words get smaller rather than take a second line. Why a person
  /// can't talk can be long, so that only gets a little smaller.
  Widget _words(String words, TextStyle style) {
    final isTight = widget.height < 60 && hasLargeText(context);
    final isReason = words == widget.refusal;
    final text = Text(
      words,
      textAlign: TextAlign.center,
      style: style,
      textScaler: isTight && isReason
          ? MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3)
          : null,
    );
    return isTight && !isReason
        ? FittedBox(fit: BoxFit.scaleDown, child: text)
        : text;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final canTalk = widget.canTalk;
    final once = widget.pressesOnce;
    final isOpen = widget.state.isMicrophoneOpen;
    final text = widget.refusal ?? (isOpen ? _open : _closed);
    final front = canTalk ? palette.onAccent : palette.text;
    final radius = BorderRadius.circular(isOpen ? 48 : 20);
    final height = widget.height;
    final (inset, size) = height < 60
        ? (0.0, 15.0)
        : height < 88
        ? (8.0, 17.0)
        : (16.0, 20.0);
    final words = TextStyle(
      fontSize: size,
      fontWeight: FontWeight.bold,
      color: front,
    );
    final face = Container(
      constraints: BoxConstraints(minHeight: height),
      // The border of the usual look takes the other 4.
      padding: EdgeInsets.all(canTalk ? inset : inset + 4),
      decoration: canTalk
          ? BoxDecoration(
              color: palette.accent,
              borderRadius: radius,
              // Shows the touch, also before the microphone is open.
              border: Border.all(
                width: 4,
                color: _isOn ? palette.text : Colors.transparent,
              ),
            )
          : null,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 12,
        children: [
          Icon(
            !canTalk
                ? Icons.mic_off_outlined
                : !isOpen
                ? Icons.mic_none
                : widget.pressesOnce || _isPressed
                ? Icons.stop_circle_outlined
                : Icons.mic,
            color: front,
          ),
          Flexible(
            // Keeps the room of the longest, so that the button does not change its size
            // under the finger.
            child: IndexedStack(
              alignment: Alignment.center,
              children: [
                for (final each in [text, _closed, _open]) _words(each, words),
              ],
            ),
          ),
        ],
      ),
    );
    return Semantics(
      container: true,
      button: true,
      enabled: canTalk,
      toggled: canTalk ? _isOn : null,
      // Short, because an open microphone can pick up a screen reader.
      label: widget.refusal ?? 'Talk',
      onTap: canTalk ? _press : null,
      excludeSemantics: true,
      child: Listener(
        onPointerDown: _onDown,
        onPointerUp: _onUp,
        onPointerCancel: _onCancel,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: canTalk && once ? _press : null,
          child: canTalk
              ? face
              : CustomPaint(painter: _Dashes(palette.muted), child: face),
        ),
      ),
    );
  }
}

/// The outline of a button that does nothing now.
class _Dashes extends CustomPainter {
  const _Dashes(this.colour);

  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    final outline = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(1),
          const Radius.circular(20),
        ),
      );
    final pen = Paint()
      ..color = colour
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    for (final line in outline.computeMetrics()) {
      for (var at = 0.0; at < line.length; at += 11) {
        canvas.drawPath(line.extractPath(at, at + 6), pen);
      }
    }
  }

  @override
  bool shouldRepaint(_Dashes old) => old.colour != colour;
}
