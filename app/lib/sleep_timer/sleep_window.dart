import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../permissions/timeouts.dart' show minutesText;
import '../screens/call_bar.dart' show attemptCall;
import '../screens/call_places.dart';
import '../screens/message_tile.dart' show timeOf;
import '../state/session.dart';
import '../theme/palette.dart';
import 'sleep_timer.dart';

/// Sets the sleep timer of the call, or changes or ends the one that is set.
Future<void> showSleepWindow(BuildContext context, SleepTimer timer) =>
    showCallWindow(context, _SleepWindow(timer));

const _times = {30: '30 min', 60: '1 hour', 120: '2 hours'};
const _quietTimes = {15: '15 min', 30: '30 min', 60: '1 hour'};

class _SleepWindow extends StatefulWidget {
  const _SleepWindow(this.timer);

  final SleepTimer timer;

  @override
  State<_SleepWindow> createState() => _SleepWindowState();
}

class _SleepWindowState extends State<_SleepWindow> {
  late final Session _session = CallPlaces.of(context).session;
  late bool _waitsForQuiet;
  var _time = const SleepPlan.after(60);
  var _quiet = const SleepPlan.quiet(30);
  bool _mutes = false;

  /// The time in the words would grow old.
  late final Timer _clock;

  SleepPlan get _plan => _waitsForQuiet ? _quiet : _time;

  @override
  void initState() {
    super.initState();
    final last = widget.timer.plan ?? widget.timer.last;
    _waitsForQuiet = last.kind == SleepKind.quiet;
    if (_waitsForQuiet) {
      _quiet = last;
    } else {
      _time = last;
    }
    _clock = Timer.periodic(const Duration(seconds: 5), (_) => setState(() {}));
    _session.addListener(_onSession);
  }

  @override
  void dispose() {
    _clock.cancel();
    _session.removeListener(_onSession);
    super.dispose();
  }

  /// There is nothing to set after the call.
  void _onSession() {
    if (_session.callChannel != null || !mounted) return;
    if (ModalRoute.of(context) case final route? when route.isActive) {
      Navigator.of(context).removeRoute(route);
    }
  }

  Future<void> _pickTime() async {
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_time.endFrom(widget.timer.clock())),
      helpText: 'Leave the call at',
    );
    if (time == null || !mounted) return;
    setState(() => _time = SleepPlan.at(time.hour * 60 + time.minute));
  }

  void _set() {
    final calls = _session.calls;
    if (_mutes && !calls.state.value.isMuted) {
      unawaited(attemptCall(context, () => calls.setMuted(true)));
    }
    widget.timer.set(_plan);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      _session.calls.state,
      _session.calls.streaming.state,
      _session.calls.watching.state,
    ]),
    builder: (context, _) {
      final palette = context.palette;
      final state = _session.calls.state.value;
      final hint = TextStyle(fontSize: 15, height: 1.5, color: palette.muted);
      return CallWindow(
        title: 'Sleep timer',
        close: widget.timer.plan == null ? 'Cancel' : null,
        actions: [
          if (widget.timer.plan != null)
            OutlinedButton(
              onPressed: () {
                widget.timer.turnOff();
                Navigator.pop(context);
              },
              child: const Text('Turn it off'),
            ),
          FilledButton(onPressed: _set, child: const Text('Set it')),
        ],
        children: [
          RadioGroup<bool>(
            groupValue: _waitsForQuiet,
            onChanged: (waits) => setState(() => _waitsForQuiet = waits!),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const RadioListTile(
                  contentPadding: EdgeInsets.zero,
                  value: false,
                  title: Text('At a set time'),
                ),
                if (!_waitsForQuiet)
                  _chips([
                    for (final MapEntry(key: minutes, value: words)
                        in _times.entries)
                      _chip(
                        words,
                        isChosen: _time == SleepPlan.after(minutes),
                        onChosen: () => _time = SleepPlan.after(minutes),
                      ),
                    ChoiceChip(
                      label: Text(
                        _time.kind == SleepKind.at
                            ? 'At ${timeOf(context, _time.endFrom(widget.timer.clock()))}'
                            : 'At a time…',
                      ),
                      selected: _time.kind == SleepKind.at,
                      onSelected: (_) => unawaited(_pickTime()),
                    ),
                  ]),
                const RadioListTile(
                  contentPadding: EdgeInsets.zero,
                  value: true,
                  title: Text('When I have been quiet for a while'),
                ),
                if (_waitsForQuiet)
                  _chips([
                    for (final MapEntry(key: minutes, value: words)
                        in _quietTimes.entries)
                      _chip(
                        words,
                        isChosen: _quiet.minutes == minutes,
                        onChosen: () => _quiet = SleepPlan.quiet(minutes),
                      ),
                  ]),
              ],
            ),
          ),
          Text(_what(context), style: hint),
          if (_share case final share?)
            Row(
              spacing: 10,
              children: [
                Icon(Icons.monitor, size: 20, color: palette.text),
                Expanded(
                  child: Text(share, style: const TextStyle(fontSize: 15)),
                ),
              ],
            ),
          if (!state.isMuted &&
              state.maySpeak &&
              !(_session.callChannel?.isMutedHere ?? false))
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Mute me now'),
              subtitle: const Text(
                'So that nobody hears you sleep. You can unmute at any time.',
              ),
              value: _mutes,
              onChanged: (mutes) => setState(() => _mutes = mutes),
            ),
        ],
      );
    },
  );

  Widget _chips(List<Widget> chips) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Wrap(spacing: 8, runSpacing: 8, children: chips),
  );

  Widget _chip(
    String words, {
    required bool isChosen,
    required VoidCallback onChosen,
  }) => ChoiceChip(
    label: Text(words),
    selected: isChosen,
    onSelected: (_) => setState(onChosen),
  );

  String _what(BuildContext context) {
    const rest =
        'Streams that you watch stop too. A minute before, Null9 shows a sign '
        'without a sound, and you can stay.';
    if (_waitsForQuiet) {
      return 'You leave after ${minutesText(_quiet.minutes)} without a word from you. '
          'While you are muted, that counts as quiet. $rest';
    }
    final now = widget.timer.clock();
    final end = _time.endFrom(now);
    final day = DateUtils.isSameDay(now, end) ? 'today' : 'tomorrow';
    final channel = _session.callChannel?.name ?? 'the call';
    return 'You leave $channel $day at ${timeOf(context, end)}. $rest';
  }

  /// What of the person's own ends too, or null.
  String? get _share {
    if (!widget.timer.endsOwnShare) return null;
    if (_session.calls.streaming.state.value.isOn) {
      return 'You are streaming. That ends then too.';
    }
    final viewers = {
      for (final viewer
          in _session.calls.watching.state.value.own?.viewers ?? const [])
        viewer.identity.split(':').first,
    }.length;
    return switch (viewers) {
      0 => 'You share your screen. That ends then too.',
      1 => 'You share your screen with 1 person. That ends then too.',
      _ => 'You share your screen with $viewers people. That ends then too.',
    };
  }
}
