import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../call/whispers.dart';
import '../recording/recording_parts.dart';
import '../screens/call_code.dart';
import '../screens/call_places.dart';
import '../screens/parts.dart';
import '../state/settings.dart';
import '../theme/palette.dart';
import 'saved_whisper.dart';
import 'whisper_parts.dart';
import 'whispers.dart';

/// Shows every device that would hear each whisper.
Future<void> showWhoHears(BuildContext context) =>
    showCallWindow(context, const _WhoHears());

/// Asks about the devices that are not verified, each by itself.
Future<void> showDeviceQuestion(BuildContext context) =>
    showCallWindow(context, const _DeviceQuestion());

/// What this person can do about whispers from [speaker], `<user id>:<session id>`.
Future<void> showWhisperOptions(BuildContext context, String speaker) =>
    showCallWindow(context, _Options(speaker: speaker));

/// Runs [change], and says so if the server did not keep it. Says [done] if it did.
Future<void> keepWhisperChoice(
  BuildContext context,
  Future<void> Function() change, {
  String? done,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await change();
    if (done != null) messenger.showSnackBar(SnackBar(content: Text(done)));
  } on ApiException catch (error) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          'Only this device keeps to that, because the server did not save it. '
          '${error.message}',
        ),
      ),
    );
  }
}

class _WhoHears extends StatelessWidget {
  const _WhoHears();

  @override
  Widget build(BuildContext context) {
    final whispers = CallPlaces.of(context).whispers!;
    return ListenableBuilder(
      listenable: whispers,
      builder: (context, _) {
        final all = [
          for (final whisper in whispers.inCall)
            if (whispers.keyOf(whisper.id) != null) whisper,
        ];
        return CallWindow(
          title: 'Who hears your whispers',
          width: 520,
          close: 'Close',
          children: [
            if (all.isEmpty)
              const MixedText([
                'None of your whispers for this server has a key.',
              ]),
            for (final whisper in all) _Whisper(whispers, whisper),
            if (all.isNotEmpty)
              Text(
                'Someone stands here once their device has the keys of the '
                'whisper. Null9 does not say why others are not available.',
                style: TextStyle(fontSize: 14, color: context.palette.muted),
              ),
          ],
        );
      },
    );
  }
}

class _Whisper extends StatelessWidget {
  const _Whisper(this.whispers, this.whisper);

  final Whispers whispers;
  final SavedWhisper whisper;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final muted = TextStyle(fontSize: 14, color: palette.muted);
    final sent = whispers.sentWith(whisper.id);
    final hasAsked = sent.any((one) => one.asking.isNotEmpty);
    final away = whispers.notAvailableIn(whisper).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Row(
          spacing: 12,
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  whisper.name,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
            Text('Hold ${whispers.keyOf(whisper.id)}', style: muted),
          ],
        ),
        Text(switch (whispers.readinessOf(whisper.id)) {
          WhisperReadiness.ready => 'Ready',
          WhisperReadiness.gettingReady => 'Getting ready',
          WhisperReadiness.nobodyThere => 'Nobody would hear it now',
          WhisperReadiness.notReady => 'Not ready',
        }, style: muted),
        for (final one in sent)
          if (one.problem case final problem?)
            Note(isError: true, text: problemInWords(problem)),
        for (final one in sent)
          if (one.listeners.isNotEmpty) ...[
            Text(
              'In ${whispers.channelName(one.target.channelId)}',
              style: muted,
            ),
            for (final device in whispers.sorted(one.listeners))
              _Device(whispers, device),
            if (one.code != null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => showCallWindow(
                    context,
                    WhisperCode.sent(
                      whisperId: whisper.id,
                      channelId: one.target.channelId,
                    ),
                  ),
                  child: const Text('Compare the whisper code'),
                ),
              ),
          ],
        if (hasAsked)
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(
              onPressed: () => unawaited(showDeviceQuestion(context)),
              child: const Text('Check devices that wait'),
            ),
          ),
        if (away.isNotEmpty)
          Text('Not available: ${namesInWords(away)}', style: muted),
        if (away.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => unawaited(whispers.askAgain()),
              child: const Text('Ask again about devices I left out'),
            ),
          ),
        if (whispers.cut.contains(whisper.id))
          const Note(
            text:
                'You can whisper to $mostOtherChannels other channels at '
                'most, and to $mostTargets groups in all. The rest of this '
                'whisper is left out.',
          ),
      ],
    );
  }
}

/// A device and what the app knows about who has it.
class _Device extends StatelessWidget {
  const _Device(this.whispers, this.device);

  final Whispers whispers;
  final WhisperDevice device;

  @override
  Widget build(BuildContext context) {
    final name = whispers.nameOf(device.userId);
    final palette = context.palette;
    final isVerified = whispers.isVerified(device);
    return MergeSemantics(
      child: Row(
        spacing: 10,
        children: [
          Avatar(id: device.userId, name: name, size: 28),
          Expanded(child: Text(name, style: const TextStyle(fontSize: 16))),
          Text(
            whispers.trustWordsOf(device),
            style: TextStyle(
              fontSize: 14,
              color: isVerified ? palette.muted : palette.warning,
            ),
          ),
        ],
      ),
    );
  }
}

class _DeviceQuestion extends StatelessWidget {
  const _DeviceQuestion();

  @override
  Widget build(BuildContext context) {
    final whispers = CallPlaces.of(context).whispers!;
    return ListenableBuilder(
      listenable: whispers,
      builder: (context, _) {
        final all = whispers.asking;
        if (all.isEmpty) {
          return const CallWindow(
            title: 'Nothing to decide',
            close: 'Close',
            children: [
              MixedText(['No device waits for your answer.']),
            ],
          );
        }
        final (device, whisper) = all.first;
        final name = whispers.nameOf(device.userId);
        return CallWindow(
          title: 'Let this device hear your whispers?',
          before: OutlinedButton(
            onPressed: () => whispers.answer(device, mayListen: false),
            child: const Text('Leave it out'),
          ),
          actions: [
            FilledButton(
              onPressed: () {
                final channelId = whispers.channelOfAsking(device);
                unawaited(whispers.answer(device, mayListen: true));
                unawaited(
                  showCallWindow(
                    context,
                    WhisperCode.sent(
                      whisperId: whisper.id,
                      channelId: channelId,
                    ),
                    replaces: true,
                  ),
                );
              },
              child: const Text('Add it'),
            ),
          ],
          children: [
            Row(
              spacing: 12,
              children: [
                Avatar(id: device.userId, name: name),
                Expanded(
                  child: MixedText([
                    'A device that says it is ',
                    Strong(name),
                    ' would hear ',
                    Strong(whisper.name),
                    '.',
                  ]),
                ),
              ],
            ),
            MixedText([
              'The name comes from the server, and you have not verified this '
                  'device. Ask $name outside Null9 whether they are here now. '
                  'If you are not sure, leave it out.',
            ]),
            Text(
              [
                'Your answer counts for this device until you edit a whisper. '
                    'After you add it, you can compare a code with $name.',
                if (all.length > 1)
                  '${all.length - 1} more to decide after this one.',
              ].join(' '),
              style: TextStyle(fontSize: 14, color: context.palette.muted),
            ),
          ],
        );
      },
    );
  }
}

/// Compares the code of one whisper, sent or heard.
class WhisperCode extends StatefulWidget {
  const WhisperCode.sent({
    super.key,
    required String this.whisperId,
    required String this.channelId,
  }) : speaker = null;

  const WhisperCode.heard({super.key, required String this.speaker})
    : whisperId = null,
      channelId = null;

  final String? whisperId;
  final String? channelId;
  final String? speaker;

  @override
  State<WhisperCode> createState() => _WhisperCodeState();
}

class _WhisperCodeState extends State<WhisperCode> {
  late final Whispers _whispers = CallPlaces.of(context).whispers!;
  String? _code;
  List<WhisperDevice> _devices = const [];
  bool _hasChanged = false;
  bool _isListening = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_isListening) return;
    _isListening = true;
    _whispers.addListener(_look);
    _read();
  }

  @override
  void dispose() {
    _whispers.removeListener(_look);
    super.dispose();
  }

  void _read() {
    if (widget.speaker case final speaker?) {
      final heard = _whispers.whisperFrom(speaker);
      _code = heard?.code;
      _devices = heard?.others ?? const [];
    } else {
      final sent = _whispers
          .sentWith(widget.whisperId!)
          .where((one) => one.target.channelId == widget.channelId)
          .firstOrNull;
      _code = sent?.code;
      _devices = sent?.listeners ?? const [];
    }
  }

  void _look() {
    final before = _code;
    setState(_read);
    if (before == null || _code == before) return;
    // A tick belongs to the code that was on screen.
    _hasChanged = true;
    final whispers = _whispers;
    final devices = _devices;
    scheduleMicrotask(() {
      for (final device in devices) {
        if (whispers.isCompared(device)) {
          whispers.setCompared(device, isCompared: false);
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) => CallWindow(
    title: 'Compare the whisper code',
    close: 'Done',
    children: switch (_code) {
      null => const [
        MixedText([
          'There is no code now. It appears once a device has the keys of the '
              'whisper.',
        ]),
      ],
      final code => [
        MixedText([
          widget.speaker == null
              ? 'Whoever hears this whisper sees the same code. Compare it with '
                    'each of them, and tick the devices that match.'
              : 'Whoever whispers to you sees the same code, and so does '
                    'everyone who hears it.',
        ]),
        if (_hasChanged)
          const Note(
            text:
                'Someone came or left, so the code changed. Compare it '
                'again.',
          ),
        CodeText(code),
        for (final device in _whispers.sorted(_devices))
          if (widget.speaker == null)
            CheckboxListTile(
              key: ValueKey((device.identity, device.deviceKey)),
              contentPadding: EdgeInsets.zero,
              secondary: Avatar(
                id: device.userId,
                name: _whispers.nameOf(device.userId),
                size: 30,
              ),
              title: Text(_whispers.nameOf(device.userId)),
              subtitle: Text(
                _whispers.isCompared(device)
                    ? 'Codes match'
                    : _whispers.trustWordsOf(device),
              ),
              value: _whispers.isCompared(device),
              onChanged: (matches) =>
                  _whispers.setCompared(device, isCompared: matches!),
            )
          else
            _Device(_whispers, device),
        Text(
          'Comparing outside Null9 is safer than reading it aloud. If it does '
          "not match, don't whisper.",
          style: TextStyle(fontSize: 14, color: context.palette.muted),
        ),
      ],
    },
  );
}

class _Options extends StatelessWidget {
  const _Options({required this.speaker});

  final String speaker;

  @override
  Widget build(BuildContext context) {
    final places = CallPlaces.of(context);
    final whispers = places.whispers!;
    final userId = speaker.split(':').first;
    final name = whispers.nameOf(userId);
    return CallWindow(
      title: 'Whispers from $name',
      close: 'Close',
      children: [
        WhisperVolume(settings: whispers.settings),
        const Divider(height: 1),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            OutlinedButton(
              onPressed: () =>
                  showCallWindow(context, WhisperCode.heard(speaker: speaker)),
              child: const Text('Compare the whisper code'),
            ),
            OutlinedButton(
              onPressed: () {
                unawaited(
                  keepWhisperChoice(
                    context,
                    () => places.session.setWhispersBlocked(
                      userId,
                      blocked: true,
                    ),
                  ),
                );
                Navigator.pop(context);
              },
              child: Text('Block whispers and pokes from $name'),
            ),
            OutlinedButton(
              onPressed: () {
                unawaited(
                  keepWhisperChoice(
                    context,
                    () => places.session.setWhispersOn(on: false),
                  ),
                );
                Navigator.pop(context);
              },
              child: const Text('Turn whispers to you off'),
            ),
          ],
        ),
        Text(
          'You then show as not available to people who pick you. You can undo '
          'both in the settings, under Whispers.',
          style: TextStyle(fontSize: 14, color: context.palette.muted),
        ),
      ],
    );
  }
}

/// How loud whispers to this person are.
class WhisperVolume extends StatelessWidget {
  const WhisperVolume({super.key, required this.settings});

  final Settings settings;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: settings,
    builder: (context, _) {
      final text = Theme.of(context).textTheme;
      final volume = settings.whisperVolume;
      final now = volume == 0 ? 'Off' : '${(volume * 100).round()}%';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Text('How loud whispers to you are: $now', style: text.titleSmall),
          Slider(
            value: volume,
            divisions: 20,
            label: now,
            semanticFormatterCallback: (value) => value == 0
                ? 'Whispers off'
                : 'Whispers at ${(value * 100).round()} percent',
            onChanged: (volume) => settings.whisperVolume = volume,
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Play a sound when someone starts to whisper'),
            value: settings.playsWhisperSound,
            onChanged: (plays) => settings.playsWhisperSound = plays,
          ),
        ],
      );
    },
  );
}
