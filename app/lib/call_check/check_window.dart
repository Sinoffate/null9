import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../screens/call_bar.dart';
import '../screens/call_places.dart';
import '../screens/encryption_sign.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import '../ui/device_picker.dart';
import '../updates/update_checks.dart';
import '../voice_input/voice_input.dart';
import 'findings.dart';
import 'sound_check.dart';
import 'this_device.dart';

/// Finds out why a call sounds bad. The person can still mute, unmute, deafen and leave.
Future<void> showSoundCheck(BuildContext context, Session session) =>
    showCallWindow(context, CheckWindow(session: session), keepsCall: true);

class CheckWindow extends StatefulWidget {
  const CheckWindow({super.key, required this.session});

  final Session session;

  @override
  State<CheckWindow> createState() => _CheckWindowState();
}

class _CheckWindowState extends State<CheckWindow> {
  Session get _session => widget.session;
  CallService get _calls => _session.calls;

  late final SoundCheck _check;
  final _top = GlobalKey();
  var _isCopied = false;

  @override
  void initState() {
    super.initState();
    final session = _session;
    _check = SoundCheck(
      voice: session.voice,
      api: session.api,
      makeRoom: _calls.check.makeRoom,
      player: _calls.check.player,
      isMutedByModerator: () => session.callChannel?.isMutedHere ?? false,
      network: networkNow,
      isPhone: defaultTargetPlatform == TargetPlatform.android,
    );
    _check.addListener(_onStep);
    FocusManager.instance.addLateKeyEventHandler(_onKey);
  }

  @override
  void dispose() {
    FocusManager.instance.removeLateKeyEventHandler(_onKey);
    _check.dispose();
    super.dispose();
  }

  /// With large text, the button that was pressed can stand far below what comes next.
  void _onStep() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (_top.currentContext case final top?) {
      Scrollable.maybeOf(top)?.position.jumpTo(0);
    }
  });

  /// Also after a press on a button of the call, which takes the keyboard with it.
  KeyEventResult _onKey(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        !(ModalRoute.isCurrentOf(context) ?? false)) {
      return KeyEventResult.ignored;
    }
    _close();
    return KeyEventResult.handled;
  }

  void _close() => Navigator.pop(context);

  void _start() {
    _isCopied = false;
    unawaited(_check.start());
  }

  Future<void> _copy() async {
    final at = DateTime.now();
    final version = (await loadPatchNotes()).first.version;
    await Clipboard.setData(
      ClipboardData(
        text: _check.findings.copied(
          at: at,
          system: systemInWords(),
          version: '$version',
        ),
      ),
    );
    if (mounted) setState(() => _isCopied = true);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    // At once, and not when the window has faded away.
    onPopInvokedWithResult: (didPop, _) {
      if (didPop) unawaited(_check.stop());
    },
    child: ListenableBuilder(
      listenable: Listenable.merge([_check, _calls.state]),
      builder: (context, _) {
        final isPhone = MediaQuery.sizeOf(context).width < phoneWidth;
        final buttons = _buttons(isPhone: isPhone);
        final [first, ...rest] = _content(context);
        return CallWindow(
          title: isPhone ? 'Why it sounds bad' : 'Find out why it sounds bad',
          actions: isPhone && buttons.length > 1 && !hasLargeText(context)
              ? [
                  Row(
                    spacing: 10,
                    children: [
                      for (final button in buttons) Expanded(child: button),
                    ],
                  ),
                ]
              : buttons,
          children: [
            KeyedSubtree(key: _top, child: first),
            ...rest,
          ],
        );
      },
    ),
  );

  List<Widget> _buttons({required bool isPhone}) => switch (_check.step) {
    CheckStep.ready => [
      OutlinedButton(onPressed: _close, child: const Text('Cancel')),
      if (_check.mustUndeafen)
        FilledButton(
          onPressed: () =>
              attemptCall(context, () => _calls.setDeafened(false)),
          child: const Text('Undeafen'),
        )
      else
        FilledButton(
          onPressed: _calls.state.value.phase == CallPhase.joining
              ? null
              : _start,
          child: const Text('Start'),
        ),
    ],
    CheckStep.done => [
      OutlinedButton.icon(
        onPressed: _copy,
        icon: Icon(_isCopied ? Icons.check : Icons.copy, size: 18),
        label: Text(
          _isCopied
              ? 'Copied'
              : isPhone
              ? 'Copy'
              : 'Copy the result',
          semanticsLabel: _isCopied ? 'Copied' : 'Copy the result',
        ),
      ),
      OutlinedButton(
        onPressed: _check.mustUndeafen ? null : _start,
        child: const Text('Check again'),
      ),
      // The arrow of a phone does it.
      if (!isPhone) FilledButton(onPressed: _close, child: const Text('Close')),
    ],
    _ => [
      OutlinedButton(
        onPressed: () => unawaited(_check.stop()),
        child: const Text('Stop'),
      ),
    ],
  };

  List<Widget> _content(BuildContext context) {
    final palette = context.palette;
    final muted = TextStyle(fontSize: 15, height: 1.5, color: palette.muted);
    final step = _check.step;
    if (step == CheckStep.ready) {
      final isInCall = _calls.state.value.phase != CallPhase.idle;
      return [
        if (_check.notice case final notice?)
          Semantics(
            liveRegion: true,
            child: Text(notice, style: const TextStyle(fontSize: 16)),
          ),
        Text(
          'Null9 listens to your microphone, measures the way to '
          '${isInCall ? 'the server' : _session.server?.name ?? 'the server'}, and plays back '
          'what arrived there. It takes about 20 seconds.',
          style: muted,
        ),
        if (_check.mustUndeafen)
          const _Hint(
            Icons.headset_off,
            'You are deafened, so you would not hear yourself. Undeafen first.',
          )
        else if (isInCall)
          const _Hint(
            Icons.mic_off,
            "The others don't hear you during the check, and see you as muted.",
          ),
      ];
    }
    final isDone = step == CheckStep.done;
    final findings = _check.findings;
    return [
      switch (step) {
        CheckStep.done => _Result(
          findings,
          voice: _session.voice,
          onPress: _help(findings.first.help),
        ),
        CheckStep.speaking => _Card(
          title: 'Say a sentence',
          children: [
            Text('For example, what you see out of the window.', style: muted),
            // It would talk over the person.
            ExcludeSemantics(
              child: ValueListenableBuilder(
                valueListenable: _check.level,
                builder: (_, level, _) => LinearProgressIndicator(
                  value: level.clamp(0, 1),
                  minHeight: 8,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
          ],
        ),
        CheckStep.asking => _Card(
          title: 'Did you hear yourself?',
          children: [
            Text(_whatPlays, style: muted),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                FilledButton(
                  onPressed: () => _check.answer(Heard.well),
                  child: const Text('Yes'),
                ),
                OutlinedButton(
                  onPressed: () => _check.answer(Heard.badly),
                  child: const Text('Yes, but badly'),
                ),
                OutlinedButton(
                  onPressed: () => _check.answer(Heard.notAtAll),
                  child: const Text('No'),
                ),
              ],
            ),
          ],
        ),
        CheckStep.playing => _Card(
          title: 'Listen',
          isSaid: false,
          children: [Text(_whatPlays, style: muted)],
        ),
        _ => _Card(
          title: 'One moment',
          isSaid: false,
          children: [
            Text(
              step == CheckStep.measuring
                  ? 'Null9 measures the way to the server.'
                  : 'Null9 opens your microphone.',
              style: muted,
            ),
          ],
        ),
      },
      if (isDone && findings.troubles.length > 1)
        _then(findings.adviceOn(findings.troubles[1]), muted),
      if (findings.isPrivate)
        Column(children: [for (final part in CheckPart.values) _lineOf(part)]),
      if (step == CheckStep.asking)
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: () => unawaited(_check.playAgain()),
            icon: const Icon(Icons.repeat, size: 18),
            label: const Text('Play it again'),
          ),
        ),
      if (_check.isOnlyHere)
        const _Hint(
          Icons.info_outline,
          'Null9 checks the rest, and plays your voice back from this device.',
          title: "You can't hear yourself back from this server",
        )
      else if (step == CheckStep.speaking || step == CheckStep.preparing)
        Text(
          'Only this device can open what you say. The server passes it on '
          'without being able to listen, and nothing is kept.',
          style: muted.copyWith(fontSize: 14),
        ),
    ];
  }

  String get _whatPlays => _check.isOnlyHere
      ? 'This is your voice as your microphone takes it.'
      : 'This is what the others get from you.';

  Widget _then(Advice advice, TextStyle style) {
    final (:title, :text, help: _) = advice;
    // It goes on after a colon, but a name stays a name.
    final start = title.startsWith('Null9')
        ? title
        : '${title[0].toLowerCase()}${title.substring(1)}';
    return MixedText([const Strong('Then: '), '$start. $text'], style: style);
  }

  Widget _lineOf(CheckPart part) {
    final step = _check.step;
    final found = _check.findings.of(part);
    if (step == CheckStep.done) return _Line(part, found);
    final now = switch (step) {
      CheckStep.measuring => CheckPart.way,
      CheckStep.playing || CheckStep.asking => CheckPart.hearing,
      _ => CheckPart.microphone,
    };
    if (part.index >= now.index) {
      return _Line(part, null, isRunning: part == now);
    }
    return _Line(part, switch (step) {
      // What was heard is looked at together with the way.
      CheckStep.measuring => (words: '', isBad: false),
      // The number comes with the result, so that nobody reads instead of listening.
      _ when part == CheckPart.way && found.isBad != null => (
        words: 'Measured',
        isBad: false,
      ),
      _ => found,
    });
  }

  /// What the button beside the advice does. Null where a menu opens instead.
  VoidCallback? _help(Help? help) => switch (help) {
    Help.unmute => () => attemptCall(context, () => _calls.setMuted(false)),
    Help.undeafen => () => attemptCall(
      context,
      () => _calls.setDeafened(false),
    ),
    Help.openSettings => () => attemptCall(context, _calls.check.openSettings),
    _ => null,
  };
}

/// One sentence about what was found, what to do, and the way there.
class _Result extends StatelessWidget {
  const _Result(this.findings, {required this.voice, required this.onPress});

  final Findings findings;
  final VoiceInput voice;

  /// Null where the button is a menu.
  final VoidCallback? onPress;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final (:title, :text, :help) = findings.first;
    final isBad = findings.troubles.isNotEmpty;
    return _Box(
      children: [
        Semantics(
          liveRegion: true,
          container: true,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              Icon(
                isBad
                    ? Icons.warning_amber_rounded
                    : Icons.check_circle_outline,
                color: isBad ? palette.warning : palette.accent,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    Text(title, style: palette.heading(19)),
                    Text(
                      text,
                      style: const TextStyle(fontSize: 16, height: 1.45),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        ?_button(help),
      ],
    );
  }

  Widget? _button(Help? help) {
    final calls = voice.calls;
    final state = calls.state.value;
    return switch (help) {
      null => null,
      // It is done, or there is no call to open the microphone in.
      Help.unmute when !state.isMuted || state.phase == CallPhase.idle => null,
      Help.undeafen when !state.isDeafened => null,
      Help.unmute => FilledButton.icon(
        onPressed: onPress,
        icon: const Icon(Icons.mic, size: 18),
        label: const Text('Unmute'),
      ),
      Help.undeafen => FilledButton(
        onPressed: onPress,
        child: const Text('Undeafen'),
      ),
      Help.openSettings => FilledButton(
        onPressed: onPress,
        child: const Text('Open the settings'),
      ),
      Help.chooseMicrophone => _Choice(
        label: findings.microphone == null
            ? 'Choose another microphone'
            : 'Choose a microphone',
        load: calls.microphones,
        choose: (device) =>
            voice.change(voice.settings.withMicrophone(device.id)),
      ),
      Help.chooseSpeaker => _Choice(
        label: 'Choose another speaker',
        load: calls.speakers,
        choose: (device) => voice.change(voice.settings.withSpeaker(device.id)),
      ),
    };
  }
}

/// A menu of devices that says which one was taken.
class _Choice extends StatefulWidget {
  const _Choice({
    required this.label,
    required this.load,
    required this.choose,
  });

  final String label;
  final Future<List<AudioDevice>> Function() load;
  final void Function(AudioDevice device) choose;

  @override
  State<_Choice> createState() => _ChoiceState();
}

class _ChoiceState extends State<_Choice> {
  String? _chosen;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 8,
    children: [
      DevicePicker(
        label: widget.label,
        load: widget.load,
        onPicked: (device) {
          widget.choose(device);
          setState(() => _chosen = device.name);
        },
      ),
      if (_chosen case final name?)
        Semantics(
          liveRegion: true,
          child: Text('Null9 uses $name now. Check again to hear it.'),
        ),
    ],
  );
}

class _Box extends StatelessWidget {
  const _Box({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        // Darker than a window, and lighter than the page of a phone.
        color: MediaQuery.sizeOf(context).width < phoneWidth
            ? palette.panel
            : palette.main,
        borderRadius: palette.corners,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: children,
      ),
    );
  }
}

/// What the person does now.
class _Card extends StatelessWidget {
  const _Card({
    required this.title,
    required this.children,
    this.isSaid = true,
  });

  final String title;
  final List<Widget> children;

  /// Whether a screen reader says it at once.
  final bool isSaid;

  @override
  Widget build(BuildContext context) => _Box(
    children: [
      Semantics(
        // Another title is another message.
        key: ValueKey(title),
        container: true,
        liveRegion: isSaid,
        child: Text(title, style: context.palette.heading(19)),
      ),
      ...children,
    ],
  );
}

/// One thing that is checked, and what came out.
class _Line extends StatelessWidget {
  const _Line(this.part, this.result, {this.isRunning = false});

  final CheckPart part;

  /// Null while there is none yet.
  final PartResult? result;
  final bool isRunning;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isBad = result?.isBad;
    final isWaiting = !isRunning && isBad == null;
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          spacing: 12,
          children: [
            if (isRunning)
              Semantics(
                label: 'Now',
                child: CheckingRing(colour: palette.accent, size: 20),
              )
            else
              Icon(
                switch (isBad) {
                  null => Icons.more_horiz,
                  true => Icons.warning_amber_rounded,
                  false => Icons.check_circle_outline,
                },
                size: 20,
                color: switch (isBad) {
                  null => palette.muted,
                  true => palette.warning,
                  false => palette.accent,
                },
              ),
            Expanded(
              // Below each other where large text leaves no room.
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                children: [
                  Text(
                    part.title,
                    style: TextStyle(
                      fontSize: 16,
                      color: isWaiting ? palette.muted : palette.text,
                    ),
                  ),
                  if (result case (:final words, isBad: _))
                    Text(
                      words,
                      style: TextStyle(
                        fontSize: 14,
                        color: isBad ?? false ? palette.warning : palette.muted,
                        fontWeight: isBad ?? false ? FontWeight.bold : null,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint(this.icon, this.text, {this.title});

  final IconData icon;
  final String? title;
  final String text;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        Icon(icon, size: 20),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (title case final title?)
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15,
                    height: 1.4,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              Text(text, style: const TextStyle(fontSize: 15, height: 1.4)),
            ],
          ),
        ),
      ],
    ),
  );
}
