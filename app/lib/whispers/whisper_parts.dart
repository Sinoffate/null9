import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../call/whispers.dart';
import '../recording/recording_parts.dart';
import '../screens/encryption_sign.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'saved_whisper.dart';
import 'whisper_windows.dart';
import 'whispers.dart';

const whisperIcon = Icons.sms_outlined;

/// Gives everything below it the person's whispers. There are none on a phone.
class WhisperScope extends InheritedNotifier<Whispers> {
  const WhisperScope({
    super.key,
    required Whispers? whispers,
    required super.child,
  }) : super(notifier: whispers);

  static Whispers? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WhisperScope>()?.notifier;
}

/// Beside someone in the list who hears this person's whisper, or who whispers to them.
class WhisperSign extends StatelessWidget {
  const WhisperSign(
    this.text, {
    super.key,
    required this.colour,
    this.fontSize = 13,
  });

  final String text;
  final Color colour;
  final double fontSize;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 4,
    children: [
      Icon(whisperIcon, size: fontSize + 2, color: colour),
      Flexible(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 140),
          child: Text(
            text,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: fontSize, color: colour),
          ),
        ),
      ),
    ],
  );
}

/// In the call panel, how far the whispers are before a key is pressed.
class WhisperReady extends StatelessWidget {
  const WhisperReady({super.key, required this.whispers});

  final Whispers whispers;

  static String? textOf(Whispers whispers) {
    final all = [
      for (final whisper in whispers.inCall)
        if (whispers.keyOf(whisper.id) != null)
          whispers.readinessOf(whisper.id),
    ];
    if (all.isEmpty) return null;
    final ready = all.where((one) => one == WhisperReadiness.ready).length;
    if (ready > 0) {
      return ready == 1 ? '1 whisper ready' : '$ready whispers ready';
    }
    if (all.contains(WhisperReadiness.notReady)) return 'Whispers not ready';
    return all.contains(WhisperReadiness.gettingReady)
        ? 'Getting whispers ready'
        : 'Nobody to whisper to now';
  }

  @override
  Widget build(BuildContext context) {
    final text = textOf(whispers);
    if (text == null) return const SizedBox.shrink();
    final colour = context.palette.listText;
    return SignButton(
      icon: Icon(whisperIcon, size: 16, color: colour),
      text: text,
      colour: colour,
      onTap: () => showWhoHears(context),
    );
  }
}

/// Why nobody hears [whisper], although its key is down. It never blames anyone, because
/// the server does not say why it can't reach someone.
String whyNobodyHears(
  Whispers whispers,
  CallState state,
  SavedWhisper whisper,
) {
  if (state.phase != CallPhase.inCall) return 'The call lost its connection.';
  final sent = whispers.sentWith(whisper.id);
  if (sent.any((one) => one.isPaused)) {
    return 'The whisper is paused until its new key is in use.';
  }
  if (sent.map((one) => one.problem).nonNulls.firstOrNull case final problem?) {
    return problemInWords(problem);
  }
  if (sent.any((one) => one.listeners.isNotEmpty)) {
    return "${whisper.name} isn't ready.";
  }
  if (sent.any((one) => one.asking.isNotEmpty)) {
    return 'You have not added any device to ${whisper.name} yet.';
  }
  return 'Nobody in ${whisper.name} is available now.';
}

String problemInWords(WhisperProblem problem) => switch (problem) {
  WhisperProblem.notAllowed => "You don't have permission to whisper there.",
  WhisperProblem.tooMany => 'There are too many whispers at once.',
  WhisperProblem.notPrivate =>
    'The server passed on something that it should have refused, so Null9 '
        'stopped the whisper.',
  WhisperProblem.wrongDevice =>
    'A device in it is not the one in your call, so Null9 stopped the whisper.',
  WhisperProblem.keepsEnding => 'It keeps ending. Null9 stopped trying.',
  WhisperProblem.failed => "Null9 couldn't set it up.",
};

/// In the call panel while the key of a whisper is down: who hears it, or that nobody
/// does.
class WhisperPanel extends StatelessWidget {
  const WhisperPanel({
    super.key,
    required this.whispers,
    required this.session,
  });

  final Whispers whispers;
  final Session session;

  static const _mostShown = 5;

  @override
  Widget build(BuildContext context) {
    final whisper = whispers.held;
    if (whisper == null) return const SizedBox.shrink();
    final palette = context.palette;
    final state = session.calls.state.value;
    final key = whispers.keyOf(whisper.id) ?? 'the key';
    final channel = session.callChannel?.name ?? 'the call';
    final style = TextStyle(fontSize: 14, color: palette.listText);
    final stopped = whispers.stoppedHearing.toList();

    if (whispers.state.isHeard) {
      final devices = whispers.sortedListeners;
      final more = devices.length - _mostShown;
      return CustomPaint(
        painter: _Dashes(palette.listTalking),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              Row(
                spacing: 8,
                children: [
                  Icon(whisperIcon, size: 18, color: palette.listTalking),
                  Expanded(
                    child: Text(
                      'Whispering to ${devicesInWords(devices.length)}',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: palette.listTalking,
                      ),
                    ),
                  ),
                ],
              ),
              for (final (device, place) in devices.take(_mostShown))
                Row(
                  spacing: 8,
                  children: [
                    Avatar(
                      id: device.userId,
                      name: whispers.nameOf(device.userId),
                      size: 20,
                    ),
                    Expanded(
                      child: Text(
                        [
                          whispers.nameOf(device.userId),
                          if (place != null) 'in $place',
                          if (!whispers.isVerified(device)) 'not verified',
                        ].join(', '),
                        overflow: TextOverflow.ellipsis,
                        style: style,
                      ),
                    ),
                  ],
                ),
              if (more > 0)
                SignButton(
                  icon: const SizedBox.shrink(),
                  text: 'and $more more',
                  colour: palette.listText,
                  onTap: () => showWhoHears(context),
                ),
              if (stopped.isNotEmpty)
                Text(
                  '${namesInWords(stopped)} stopped hearing you',
                  style: style.copyWith(color: palette.listDanger),
                ),
              Text(
                "Nobody else can hear you. Let go of $key to stop.",
                style: style,
              ),
            ],
          ),
        ),
      );
    }

    final isLost = whispers.state.isLost;
    if (!whispers.isWarned && !isLost) {
      return Text('Starting to whisper to ${whisper.name}', style: style);
    }
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.leave,
        borderRadius: palette.corners,
      ),
      child: DefaultTextStyle.merge(
        style: TextStyle(fontSize: 14, color: palette.onLeave),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [
            const Text(
              'Nobody hears you',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
            ),
            Text(
              isLost
                  ? "Null9 can't see any more whether you hold $key."
                  : whyNobodyHears(whispers, state, whisper),
            ),
            Text(
              [
                'Your microphone is closed.',
                if (!isLost && !state.isMuted)
                  'Let go of $key to talk in $channel again.',
              ].join(' '),
            ),
            if (isLost)
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  foregroundColor: palette.onLeave,
                  side: BorderSide(color: palette.onLeave),
                ),
                onPressed: whispers.openMicrophone,
                child: Text(
                  state.isMuted ? "I'm done whispering" : 'Open my microphone',
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Unlike the frame of anything else, so that nobody takes a whisper for the call.
class _Dashes extends CustomPainter {
  const _Dashes(this.colour);

  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = colour
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final frame = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(1),
          const Radius.circular(12),
        ),
      );
    for (final edge in frame.computeMetrics()) {
      for (var at = 0.0; at < edge.length; at += 9) {
        canvas.drawPath(edge.extractPath(at, at + 5), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_Dashes old) => old.colour != colour;
}

/// Above the open channel: who whispers to this person, and what there is to decide.
class WhisperNotes extends StatelessWidget {
  const WhisperNotes({super.key, required this.whispers});

  final Whispers whispers;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: whispers,
    builder: (context, _) => Column(
      children: [
        for (final note in [
          for (final one in whispers.toMe) _heard(context, one),
          ..._asking(context),
          for (final name in whispers.impostors)
            Note(
              title:
                  'A device claims to be $name, but it is not the one in '
                  'your call.',
              text: 'It was left out of your whisper.',
            ),
        ])
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 12, 28, 0),
            child: note,
          ),
      ],
    ),
  );

  Widget _heard(BuildContext context, Whisperer one) {
    final others = {
      for (final device in one.whisper.others) whispers.nameOf(device.userId),
    }.toList();
    return Note(
      icon: whisperIcon,
      title: one.isNow
          ? '${one.name} is whispering to you.'
          : '${one.name} whispered to you.',
      text: [
        if (!one.whisper.isKnown) 'Not verified.',
        others.isEmpty
            ? 'Nobody else in your channel hears it.'
            : 'In your channel, ${namesInWords(others)} can hear it too.',
      ].join(' '),
      action: OutlinedButton(
        onPressed: () =>
            unawaited(showWhisperOptions(context, one.whisper.speaker)),
        child: const Text('Options', semanticsLabel: 'Options for whispers'),
      ),
    );
  }

  Iterable<Widget> _asking(BuildContext context) sync* {
    final asking = whispers.asking;
    if (asking.isEmpty) return;
    final names = {
      for (final (device, _) in asking) whispers.nameOf(device.userId),
    }.toList();
    yield Note(
      title: asking.length == 1
          ? 'A device that says it is ${names.single} wants to hear your '
                'whispers.'
          : '${asking.length} devices that say they are ${namesInWords(names)} '
                'want to hear your whispers.',
      text: asking.length == 1
          ? 'It is not verified and hears nothing until you add it.'
          : 'They are not verified and hear nothing until you add them.',
      action: OutlinedButton(
        onPressed: () => unawaited(showDeviceQuestion(context)),
        child: const Text('Check'),
      ),
    );
  }
}
