import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:voice_messages/voice_messages.dart';

import '../theme/palette.dart';
import 'voice_file.dart';
import 'voice_player.dart';

/// Plays a message, shows how long it is, and lets the person jump in it.
class VoiceControls extends StatefulWidget {
  const VoiceControls({
    super.key,
    required this.player,
    required this.id,
    required this.message,
    this.claimed = Duration.zero,
    this.load,
    this.isDraft = false,
  });

  final VoicePlayer player;

  /// What [player] knows it by.
  final Object id;

  /// Null until it is loaded.
  final VoiceMessage? message;

  /// How long it says that it is, for as long as nobody knows better.
  final Duration claimed;

  /// Gets the message when the person first plays it. Answers null if that did not work, and
  /// has said so.
  final Future<VoiceMessage?> Function()? load;

  /// Whether it was not sent yet. Then there is less to choose.
  final bool isDraft;

  @override
  State<VoiceControls> createState() => _VoiceControlsState();
}

class _VoiceControlsState extends State<VoiceControls> {
  bool _isLoading = false;

  /// Where the person holds the slider now, in samples.
  double? _held;
  String? _problem;

  VoicePlayer get _player => widget.player;

  Future<void> _play() async {
    setState(() => _problem = null);
    var message = widget.message;
    if (message == null) {
      setState(() => _isLoading = true);
      message = await widget.load?.call();
      if (!mounted) return;
      setState(() => _isLoading = false);
      if (message == null) return;
    }
    _say(await _player.play(widget.id, message));
  }

  Future<void> _jump(double place) async {
    setState(() => _held = null);
    if (widget.message case final message?) {
      _say(await _player.jump(widget.id, message, place.round()));
    }
  }

  void _say(bool isFine) {
    if (!isFine && mounted) {
      setState(() => _problem = 'Null9 could not play this to its end.');
    }
  }

  Widget _button(Palette palette, bool isPlaying) {
    if (_isLoading) {
      return const SizedBox.square(
        dimension: 48,
        child: Center(
          child: SizedBox.square(
            dimension: 24,
            child: CircularProgressIndicator(
              semanticsLabel: 'Loading the voice message',
            ),
          ),
        ),
      );
    }
    return IconButton(
      tooltip: isPlaying
          ? 'Pause'
          : widget.isDraft
          ? 'Listen'
          : 'Play',
      color: palette.text,
      autofocus: widget.isDraft,
      style: widget.isDraft
          ? null
          : IconButton.styleFrom(
              backgroundColor: palette.selection,
              foregroundColor: palette.listText,
            ),
      icon: Icon(isPlaying ? Icons.pause : Icons.play_arrow),
      onPressed: isPlaying ? _player.pause : () => unawaited(_play()),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _player,
    builder: (context, _) {
      final palette = context.palette;
      final message = widget.message;
      final isPlaying = _player.playing == widget.id;
      final all = (message?.samples ?? 0).toDouble();
      final place = min(_held ?? _player.placeOf(widget.id).toDouble(), all);
      final length = message?.length ?? widget.claimed;
      final now = voiceLength(place.round());
      final speed = _player.speed;
      final speedText = '${speed == 1.5 ? '1.5' : '${speed.round()}'}x';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              _button(palette, isPlaying),
              Expanded(
                child: _Line(
                  place: place,
                  all: all,
                  onMoved: message == null
                      ? null
                      : (place) => setState(() => _held = place),
                  onLeft: message == null
                      ? null
                      : (place) => unawaited(_jump(place)),
                ),
              ),
              Semantics(
                label: now > Duration.zero || isPlaying
                    ? '${lengthInWords(now)} of ${lengthInWords(length)}'
                    : lengthInWords(length),
                excludeSemantics: true,
                child: Text(
                  now > Duration.zero || isPlaying
                      ? '${clock(now)} of ${clock(length)}'
                      : clock(length),
                  style: TextStyle(fontSize: 14, color: palette.text),
                ),
              ),
              if (!widget.isDraft)
                Tooltip(
                  message: 'Speed',
                  child: TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: palette.text,
                      minimumSize: const Size(48, 48),
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                    ),
                    onPressed: () async => _say(await _player.changeSpeed()),
                    child: Text(speedText),
                  ),
                )
              else
                const SizedBox(width: 10),
            ],
          ),
          if (_problem case final problem?)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  problem,
                  style: TextStyle(fontSize: 14, color: palette.muted),
                ),
              ),
            ),
        ],
      );
    },
  );
}

/// Where the message is now. The arrow keys move it by 5 seconds.
class _Line extends StatefulWidget {
  const _Line({
    required this.place,
    required this.all,
    required this.onMoved,
    required this.onLeft,
  });

  /// Both in samples.
  final double place;
  final double all;

  /// While a finger or the mouse moves it. Null while there is nothing to move in.
  final ValueChanged<double>? onMoved;

  /// Once the person let go of it.
  final ValueChanged<double>? onLeft;

  @override
  State<_Line> createState() => _LineState();
}

class _LineState extends State<_Line> {
  static const _step = 5 * voiceRate;
  bool _hasFocus = false;

  void _move(int by) =>
      widget.onLeft?.call((widget.place + by).clamp(0, widget.all));

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    final by = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft || LogicalKeyboardKey.arrowDown => -_step,
      LogicalKeyboardKey.arrowRight || LogicalKeyboardKey.arrowUp => _step,
      _ => null,
    };
    if (by == null) return KeyEventResult.ignored;
    if (event is! KeyUpEvent) _move(by);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isOn = widget.onLeft != null;
    String at(double place) => lengthInWords(voiceLength(place.round()));
    return Semantics(
      slider: true,
      enabled: isOn,
      label: 'Place in the message',
      value: at(widget.place),
      increasedValue: at(min(widget.place + _step, widget.all)),
      decreasedValue: at(max(widget.place - _step, 0)),
      onIncrease: isOn ? () => _move(_step) : null,
      onDecrease: isOn ? () => _move(-_step) : null,
      child: Focus(
        debugLabel: 'Place in the message',
        canRequestFocus: isOn,
        onKeyEvent: _onKey,
        onFocusChange: (hasFocus) => setState(() => _hasFocus = hasFocus),
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(
              width: 2,
              color: _hasFocus ? palette.accent : Colors.transparent,
            ),
            borderRadius: palette.corners,
          ),
          child: ExcludeSemantics(
            // Its own keys would move it by a twentieth of the message.
            child: ExcludeFocus(
              child: SliderTheme(
                data: SliderThemeData(
                  trackHeight: 6,
                  activeTrackColor: palette.accent,
                  inactiveTrackColor: palette.line,
                  disabledActiveTrackColor: palette.accent,
                  disabledInactiveTrackColor: palette.line,
                  thumbColor: palette.accent,
                  disabledThumbColor: palette.accent,
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 7,
                    disabledThumbRadius: 7,
                    elevation: 0,
                    pressedElevation: 0,
                  ),
                  overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: 14,
                  ),
                ),
                child: Slider(
                  max: max(widget.all, 1),
                  value: widget.place,
                  onChanged: widget.onMoved,
                  onChangeEnd: widget.onLeft,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
