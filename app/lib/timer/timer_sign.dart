import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../screens/call_places.dart';
import '../screens/sign_row.dart';
import '../state/settings.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'call_timer.dart';
import 'call_timers.dart';
import 'end_text.dart';

const _soundName = 'timer.sound';

/// Whether this device plays the sounds of timers.
bool playsTimerSound(Settings settings) =>
    settings.choice<bool>(_soundName) ?? true;

void setTimerSound(Settings settings, {required bool isOn}) =>
    settings.setChoice(_soundName, isOn ? null : false);

/// What the timer is at now, in words. [title] is that of the round. Streamer mode hides
/// addresses and invites in its name.
typedef _Words = ({String text, String detail, String title});

_Words _wordsOf(
  BuildContext context,
  CallTimers timers,
  CallTimer timer,
  TimerMoment now,
) {
  final plan = timer.plan;
  String safe(String text) => StreamerScope.safeText(context, text);
  if (timer.isStopped) {
    final words = '${timers.stopper} stopped the timer';
    return (text: words, detail: '', title: words);
  }
  final title = safe(plan.titleOf(now.number));
  return switch (now.phase) {
    TimerPhase.over => (
      text: 'Time is up',
      detail: plan.rounds == 1 ? title : '${plan.rounds} rounds',
      title: 'Time is up',
    ),
    TimerPhase.pause => (
      text: clockText(now.seconds),
      detail:
          'Break, then ${plan.name.isEmpty ? 'round' : safe(plan.name)} '
          '${now.number + 1}',
      title: 'Break',
    ),
    TimerPhase.round => (
      text: clockText(now.seconds),
      detail: title,
      title: title.isEmpty ? 'Timer' : title,
    ),
  };
}

/// The timer above the people in a call.
class TimerSign extends StatelessWidget {
  const TimerSign({super.key, required this.timers});

  final CallTimers timers;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([timers, timers.moment]),
    builder: (context, _) {
      final timer = timers.timer;
      final now = timers.moment.value;
      if (timer == null || now == null) return const SizedBox.shrink();
      final words = _wordsOf(context, timers, timer, now);
      final isCounting = timers.isRunning;
      final detail = isCounting && !timers.isConnected
          ? 'Reconnecting'
          : words.detail;
      final palette = context.palette;
      return CallSign(
        leading: isCounting
            ? _Ring(
                part: now.part,
                colour: now.phase == TimerPhase.pause
                    ? palette.muted
                    : palette.accent,
                track: palette.line,
              )
            : Icon(
                timer.isStopped
                    ? Icons.timer_off_outlined
                    : Icons.notifications_none,
                size: 20,
              ),
        text: words.text,
        detail: detail,
        label: isCounting
            ? [
                'Timer',
                if (detail.isNotEmpty) detail,
                '${spokenTime(now.seconds)} left',
              ].join(', ')
            : [words.text, if (detail.isNotEmpty) detail].join(', '),
        builder: (_, close) => _TimerPanel(
          timers: timers,
          settings: CallPlaces.of(context).settings,
          close: close,
        ),
      );
    },
  );
}

/// How much is left. It moves once a second and never blinks.
class _Ring extends StatelessWidget {
  const _Ring({required this.part, required this.colour, required this.track});

  final double part;
  final Color colour;
  final Color track;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: const Size.square(20),
    painter: _RingPainter(part, colour, track),
  );
}

class _RingPainter extends CustomPainter {
  const _RingPainter(this.part, this.colour, this.track);

  final double part;
  final Color colour;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4;
    final circle = (Offset.zero & size).deflate(2);
    canvas
      ..drawOval(circle, paint..color = track)
      ..drawArc(circle, -pi / 2, -2 * pi * part, false, paint..color = colour);
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.part != part || old.colour != colour || old.track != track;
}

/// Who started the timer, when all of it ends, and what this person can do about it.
class _TimerPanel extends StatefulWidget {
  const _TimerPanel({
    required this.timers,
    required this.settings,
    required this.close,
  });

  final CallTimers timers;
  final Settings settings;
  final VoidCallback close;

  @override
  State<_TimerPanel> createState() => _TimerPanelState();
}

class _TimerPanelState extends State<_TimerPanel> {
  bool _isBusy = false;

  Future<void> _do(Future<String?> Function() how) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _isBusy = true);
    final problem = await how();
    if (mounted) setState(() => _isBusy = false);
    if (problem != null) {
      messenger.showSnackBar(SnackBar(content: Text(problem)));
    } else if (mounted) {
      widget.close();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      widget.timers,
      widget.timers.moment,
      widget.settings,
    ]),
    builder: (context, _) {
      final timers = widget.timers;
      final timer = timers.timer;
      final now = timers.moment.value;
      final endsAt = timers.endsAt;
      if (timer == null || now == null || endsAt == null) {
        return const Text('There is no timer any more.');
      }
      final palette = context.palette;
      final ends = endText(context, endsAt);
      final isOver = now.phase == TimerPhase.over;
      final about = timer.isStopped
          ? '${timers.starter} started it.'
          : isOver
          ? '${timer.plan.rounds == 1 ? 'Ended' : '${timer.plan.rounds} rounds, ended'} '
                '$ends.'
          : '${timers.starter} started it${timers.isForTeams ? ' for all teams' : ''}. '
                '${timer.plan.rounds == 1 ? 'It' : 'All of it'} ends $ends.';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: 12,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _wordsOf(context, timers, timer, now).title,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(about, style: TextStyle(fontSize: 15, color: palette.muted)),
            ],
          ),
          if (timers.isRunning)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Sound at the end'),
              subtitle: const Text('On this device, for all timers'),
              value: playsTimerSound(widget.settings),
              onChanged: (isOn) => setTimerSound(widget.settings, isOn: isOn),
            ),
          if (timers.mayStop)
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(
                onPressed: _isBusy ? null : () => unawaited(_do(timers.stop)),
                child: const Text('Stop the timer'),
              ),
            )
          else if (!timers.isRunning)
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                if (isOver && timers.isMine)
                  OutlinedButton.icon(
                    onPressed: _isBusy
                        ? null
                        : () => unawaited(_do(() => timers.start(timer.plan))),
                    icon: const Icon(Icons.repeat),
                    label: const Text('Again'),
                  ),
                OutlinedButton(
                  onPressed: () {
                    widget.close();
                    timers.close();
                  },
                  child: const Text('Close'),
                ),
              ],
            ),
        ],
      );
    },
  );
}

/// One line about the timer for the panel of the call, which every page has.
class TimerLine extends StatelessWidget {
  const TimerLine({super.key, required this.timers});

  final CallTimers timers;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([timers, timers.moment]),
    builder: (context, _) {
      final timer = timers.timer;
      final now = timers.moment.value;
      if (timer == null || now == null) return const SizedBox.shrink();
      final words = _wordsOf(context, timers, timer, now);
      final style = TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.bold,
        fontFeatures: const [FontFeature.tabularFigures()],
        color: context.palette.listText,
      );
      return Semantics(
        label: timers.isRunning
            ? '${words.title}, ${spokenTime(now.seconds)} left'
            : words.text,
        excludeSemantics: true,
        child: Row(
          spacing: 6,
          children: [
            Icon(Icons.schedule, size: 16, color: context.palette.listText),
            Expanded(
              child: Text(
                words.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: style,
              ),
            ),
            if (timers.isRunning) Text(words.text, style: style),
          ],
        ),
      );
    },
  );
}
