import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:voice_messages/voice_messages.dart';

import '../files/file_list.dart';
import '../files/outgoing_file.dart';
import '../screens/parts.dart';
import '../screens/slow_mode.dart';
import '../state/slow_wait.dart';
import '../state/timeline.dart';
import '../theme/palette.dart';
import '../theme/reading.dart';
import 'voice_controls.dart';
import 'voice_draft.dart';
import 'voice_file.dart';
import 'voice_message_scope.dart';

/// Starts a voice message in [draft]. A [VoiceBar] has to show it from then on.
///
/// There is nothing here where nobody can record.
class RecordVoiceButton extends StatelessWidget {
  const RecordVoiceButton({
    super.key,
    required this.draft,
    required this.maxFileBytes,
  });

  /// The one place for a voice message that is not sent yet.
  final ValueNotifier<VoiceDraft?> draft;

  /// The largest file that the server takes.
  final int maxFileBytes;

  void _record(VoiceMessageScope scope) {
    if (draft.value != null) return;
    scope.player.pause();
    final started = VoiceDraft(scope.voice, maxBytes: maxFileBytes);
    draft.value = started;
    unawaited(started.start());
  }

  @override
  Widget build(BuildContext context) {
    final scope = VoiceMessageScope.of(context);
    if (scope == null) return const SizedBox.shrink();
    final calls = scope.voice.calls;
    return ListenableBuilder(
      listenable: Listenable.merge([calls.state, calls.viewerVoice.state]),
      builder: (context, _) => IconButton(
        tooltip: scope.voice.canRecord
            ? 'Record a voice message'
            : 'You are in a call, so your microphone is taken',
        color: context.palette.text,
        icon: const Icon(Icons.mic_none),
        onPressed: scope.voice.canRecord ? () => _record(scope) : null,
      ),
    );
  }
}

/// Shows the voice message that is recorded in [place], or [orElse] while there is none.
class VoiceBar extends StatelessWidget {
  const VoiceBar({
    super.key,
    required this.place,
    required this.whoCanListen,
    required this.onSend,
    this.orElse = const SizedBox.shrink(),
  }) : wait = null;

  /// For a channel or a thread in one.
  VoiceBar.of(
    Timeline timeline, {
    super.key,
    VoidCallback? onSent,
    this.orElse = const SizedBox.shrink(),
  }) : place = timeline.voiceDraft,
       wait = timeline.wait,
       whoCanListen =
           'Whoever runs this server can listen to voice messages in channels. '
           'Calls stay private.',
       onSend = ((file) {
         unawaited(timeline.send('', files: [file], comesBack: true));
         onSent?.call();
       });

  final ValueNotifier<VoiceDraft?> place;

  /// How long slow mode still lasts. Null where there is none.
  final SlowWait? wait;

  /// Stands above the recording all the time.
  final String whoCanListen;
  final void Function(OutgoingFile file) onSend;
  final Widget orElse;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: place,
    builder: (context, draft, _) =>
        switch ((draft, VoiceMessageScope.of(context))) {
          (final draft?, final scope?) => _Bar(
            key: ObjectKey(draft),
            place: place,
            wait: wait,
            whoCanListen: whoCanListen,
            draft: draft,
            scope: scope,
            onSend: onSend,
          ),
          _ => orElse,
        },
  );
}

/// The microphone is only recorded while this is there to show it.
class _Bar extends StatefulWidget {
  const _Bar({
    super.key,
    required this.place,
    required this.wait,
    required this.whoCanListen,
    required this.draft,
    required this.scope,
    required this.onSend,
  });

  final ValueNotifier<VoiceDraft?> place;
  final SlowWait? wait;
  final String whoCanListen;
  final VoiceDraft draft;
  final VoiceMessageScope scope;
  final void Function(OutgoingFile file) onSend;

  @override
  State<_Bar> createState() => _BarState();
}

class _BarState extends State<_Bar> {
  /// Throwing away less than this needs no question.
  static const _short = Duration(seconds: 5);

  /// From here on, the bar says how much is left.
  static const _late = Duration(minutes: 9, seconds: 30);

  AppLifecycleListener? _hiding;
  bool _isSending = false;

  VoiceDraft get _draft => widget.draft;

  @override
  void initState() {
    super.initState();
    // A phone gives an app no sound from the microphone once it is out of sight.
    if (defaultTargetPlatform == TargetPlatform.android) {
      _hiding = AppLifecycleListener(onHide: _draft.stop);
    }
  }

  @override
  void dispose() {
    _hiding?.dispose();
    final (draft, player) = (_draft, widget.scope.player);
    // Others may listen to these, and can't be built again right now.
    scheduleMicrotask(() {
      draft.stop();
      if (player.playing == draft) player.pause();
    });
    super.dispose();
  }

  Future<void> _send() async {
    if (_isSending || (widget.wait?.isOn ?? false)) return;
    setState(() => _isSending = true);
    final file = await _draft.finish();
    if (mounted) setState(() => _isSending = false);
    // It says itself why there is none.
    if (file == null || !_forget()) return;
    widget.onSend(file);
  }

  /// Answers whether it was still there.
  bool _forget() {
    final place = widget.place;
    if (place.value != _draft) return false;
    widget.scope.player.forget(_draft);
    place.value = null;
    // The bar goes with the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => _draft.dispose());
    return true;
  }

  Future<void> _throwAway() async {
    _draft.stop();
    if (_draft.phase != DraftPhase.failed && _draft.length >= _short) {
      final isSure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Throw this voice message away?'),
          content: Text(
            'It is ${lengthInWords(_draft.length)} long, and nobody has heard '
            'it yet.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Keep it'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Throw away'),
            ),
          ],
        ),
      );
      if (isSure != true) return;
    }
    _forget();
  }

  /// What the person has to know about the recording now.
  String? get _news => switch (_draft.end) {
    DraftEnd.longest =>
      'The recording stopped, because a voice message can last '
          '${longestVoiceMessage.inMinutes} minutes. It is not sent yet.',
    DraftEnd.largest =>
      'The recording stopped, because this server takes files of up to '
          '${sizeText(_draft.maxBytes)}. It is not sent yet.',
    DraftEnd.call =>
      'The recording stopped, because a call needs the microphone. It is '
          'not sent yet.',
    null when _draft.phase == DraftPhase.recording && _draft.length >= _late =>
      'The recording stops by itself at ${longestVoiceMessage.inMinutes} '
          'minutes.',
    null => null,
  };

  String _length({required bool isShort}) {
    final length = _draft.length;
    if (length < _late) {
      return isShort ? clock(length) : 'Recording ${clock(length)}';
    }
    final left = clock(longestVoiceMessage - length);
    return isShort ? '$left left' : 'Recording ${clock(length)}, $left left';
  }

  List<Widget> _parts(Palette palette, double width) {
    // Everything grows with the text.
    final room = width / ReadingScope.room(context);
    Widget send({required bool isFilled}) {
      if (widget.wait case final wait? when wait.isOn) {
        return SlowSend(wait: wait);
      }
      final onPressed = _isSending ? null : () => unawaited(_send());
      const icon = Icon(Icons.send_outlined);
      if (isFilled && room >= 330) {
        return FilledButton.icon(
          onPressed: onPressed,
          icon: icon,
          label: const Text('Send'),
        );
      }
      return IconButton(
        tooltip: 'Send',
        color: palette.text,
        onPressed: onPressed,
        icon: icon,
      );
    }

    final bin = IconButton(
      tooltip: 'Throw away',
      color: palette.text,
      icon: const Icon(Icons.delete_outline),
      onPressed: _isSending ? null : () => unawaited(_throwAway()),
    );
    switch (_draft.phase) {
      case DraftPhase.opening:
        return [bin, const Expanded(child: Text('Opening the microphone…'))];
      case DraftPhase.finishing:
        return [bin, const Expanded(child: Text('One moment…'))];
      case DraftPhase.failed:
        return [
          const SizedBox(width: 8),
          Expanded(child: Problem(_draft.problem!)),
          TextButton(onPressed: _forget, child: const Text('Close')),
        ];
      case DraftPhase.ready:
        return [
          bin,
          Expanded(
            child: VoiceControls(
              player: widget.scope.player,
              id: _draft,
              message: _draft.message,
              isDraft: true,
            ),
          ),
          send(isFilled: true),
        ];
      case DraftPhase.recording:
        final length = Text(
          _length(isShort: room < 520),
          style: const TextStyle(fontWeight: FontWeight.bold),
        );
        return [
          bin,
          Icon(Icons.fiber_manual_record, size: 16, color: palette.danger),
          const SizedBox(width: 8),
          if (room < 330)
            Expanded(child: length)
          else ...[
            length,
            const SizedBox(width: 10),
            Expanded(
              child: ExcludeSemantics(
                child: SizedBox(
                  height: 28,
                  child: ValueListenableBuilder(
                    valueListenable: _draft.levels,
                    builder: (_, levels, _) =>
                        CustomPaint(painter: _Levels(levels, palette.accent)),
                  ),
                ),
              ),
            ),
          ],
          if (room >= 330)
            OutlinedButton.icon(
              autofocus: true,
              onPressed: _draft.stop,
              icon: const Icon(Icons.stop),
              label: const Text('Stop'),
            )
          else
            IconButton(
              autofocus: true,
              tooltip: 'Stop',
              color: palette.text,
              onPressed: _draft.stop,
              icon: const Icon(Icons.stop),
            ),
          send(isFilled: false),
        ];
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_draft, widget.wait]),
    builder: (context, _) {
      final palette = context.palette;
      final small = TextStyle(fontSize: 14, color: palette.muted);
      return Semantics(
        container: true,
        explicitChildNodes: true,
        label: 'Voice message',
        child: _InRoom(
          children: [
            if (_news case final news?)
              Semantics(liveRegion: true, child: Text(news, style: small)),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [
                Icon(Icons.info_outline, size: 18, color: palette.muted),
                Expanded(child: Text(widget.whoCanListen, style: small)),
              ],
            ),
            Container(
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              decoration: BoxDecoration(
                color: palette.panel,
                border: Border.all(color: palette.accent),
                borderRadius: palette.corners,
              ),
              child: LayoutBuilder(
                builder: (context, box) =>
                    Row(children: _parts(palette, box.maxWidth)),
              ),
            ),
          ],
        ),
      );
    },
  );
}

/// [children] below each other. Words with more space may scroll, so that the buttons at the
/// end stay on the screen.
class _InRoom extends StatelessWidget {
  const _InRoom({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final all = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: children,
    );
    if (!ReadingScope.isRoomy(context)) {
      return all;
    }
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.35,
      ),
      child: SingleChildScrollView(reverse: true, child: all),
    );
  }
}

/// How loud the last seconds were, the newest on the right of those before.
class _Levels extends CustomPainter {
  const _Levels(this.levels, this.colour);

  final List<double> levels;
  final Color colour;

  static const _width = 3.0;
  static const _step = 6.0;

  @override
  void paint(Canvas canvas, Size size) {
    final room = size.width ~/ _step;
    final shown = levels.length > room
        ? levels.sublist(levels.length - room)
        : levels;
    final paint = Paint()..color = colour;
    for (final (at, level) in shown.indexed) {
      final height = _width + (size.height - _width) * level.clamp(0, 1);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(at * _step, (size.height - height) / 2, _width, height),
          const Radius.circular(_width / 2),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_Levels old) =>
      old.levels != levels || old.colour != colour;
}
