import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../call/microphone_test.dart';
import '../call/noise_removal.dart';
import '../sounds/tone_player.dart';
import '../sounds/tone_settings.dart';
import '../ui/device_watch.dart';
import 'voice_gate.dart';
import 'voice_settings.dart';

/// The microphone, the speaker, a test of both, and what opens the microphone.
class SoundSettings extends StatefulWidget {
  const SoundSettings({
    super.key,
    required this.settings,
    required this.onChanged,
    required this.microphones,
    required this.speakers,
    this.canSplitSpeakers = false,
    required this.test,
    this.callLevel,
    this.check,
    this.isForMusic = false,
    this.hasNightVoice = false,
    this.sounds,
    this.appSounds,
    this.usesButton = false,
    this.hasSigns = false,
    this.countsByKey = false,
    this.timerSound,
    this.onTimerSound,
    this.readySound,
    this.onReadySound,
  });

  /// Whether ready checks make a sound. Null where there are none.
  final bool? readySound;
  final ValueChanged<bool>? onReadySound;

  /// Whether hotkeys can change a counter, which makes a sound.
  final bool countsByKey;

  /// Whether the end of a timer makes a sound. Null where there are no timers.
  final bool? timerSound;
  final ValueChanged<bool>? onTimerSound;

  final VoiceSettings settings;
  final ValueChanged<VoiceSettings> onChanged;
  final Future<List<AudioDevice>> Function() microphones;
  final Future<List<AudioDevice>> Function() speakers;

  /// Whether to offer a speaker for each kind of sound.
  final bool canSplitSpeakers;
  final MicrophoneTest test;

  /// How loud the microphone is in the current call, or null outside a call. The
  /// test is off during a call, because it would play over the other people.
  final Stream<double>? callLevel;

  /// Whether the channel of the current call is for music, so that no noise is taken out.
  final bool isForMusic;

  /// Whether night voice is on, which removes less noise and opens at a quieter sound.
  final bool hasNightVoice;

  /// Finds out why a call sounds bad: what the server is called, and what starts it.
  final (String, VoidCallback)? check;

  /// Plays the sounds for muting, deafening, joining and leaving. Null where the system can't.
  final TonePlayer? sounds;

  /// Shown in place of those sounds, for who can share them.
  final Widget? appSounds;

  /// Whether push to talk uses a button on the screen. A phone has no key to hold.
  final bool usesButton;

  /// Whether the person sees anything about raised hands.
  final bool hasSigns;

  @override
  State<SoundSettings> createState() => _SoundSettingsState();
}

class _SoundSettingsState extends State<SoundSettings> {
  late final _microphones = DeviceWatch(() => widget.microphones(), _onDevices);
  late final _speakers = DeviceWatch(() => widget.speakers(), _onDevices);

  /// The devices that the test plays through. It ends when one of them is gone, because
  /// the system may go on with another one.
  List<(AudioDevice, DeviceWatch<AudioDevice>)> _tested = const [];
  StreamSubscription<double>? _callLevel;
  Timer? _testLevel;
  final _level = ValueNotifier<double>(0);
  String? _problem;

  bool get _isTesting => _testLevel != null;

  @override
  void initState() {
    super.initState();
    _microphones;
    _speakers;
    _followCall();
  }

  @override
  void didUpdateWidget(SoundSettings old) {
    super.didUpdateWidget(old);
    if (old.callLevel == widget.callLevel) return;
    if (widget.callLevel != null) _stopTest();
    _followCall();
  }

  @override
  void dispose() {
    unawaited(_callLevel?.cancel());
    _testLevel?.cancel();
    _microphones.dispose();
    _speakers.dispose();
    unawaited(widget.test.stop());
    _level.dispose();
    super.dispose();
  }

  void _followCall() {
    unawaited(_callLevel?.cancel());
    _level.value = 0;
    _callLevel = widget.callLevel?.listen((level) => _level.value = level);
  }

  void _onDevices() {
    for (final (device, watch) in _tested) {
      if (!_isTesting || device.isIn(watch.devices)) continue;
      _stopTest();
      _problem = '${device.realName} was unplugged, so the test stopped.';
      break;
    }
    setState(() {});
  }

  /// Whether night voice takes the place of the person's own choice.
  bool get _isGentler =>
      widget.hasNightVoice && widget.settings.noise == NoiseSuppression.strong;
  double get _softPart => widget.hasNightVoice ? VoiceGate.softPart : 1;

  AudioDevice? _find(DeviceWatch<AudioDevice> watch, String? id) =>
      watch.devices.where((device) => device.id == id).firstOrNull;

  void _startTest() {
    final VoiceSettings(:microphoneId, :speakerId) = widget.settings;
    for (final (id, watch, name) in [
      (microphoneId, _microphones, 'microphone'),
      (speakerId, _speakers, 'speaker'),
    ]) {
      if (id == null || _find(watch, id) != null) continue;
      // The test would use another one without saying so.
      return setState(
        () => _problem = 'Your $name is not connected. Choose another one.',
      );
    }
    _tested = [
      for (final (id, watch) in [
        (microphoneId, _microphones),
        (speakerId, _speakers),
      ])
        // The system's choice is the first one.
        if (id == null ? watch.devices.firstOrNull : _find(watch, id)
            case final device?)
          (device, watch),
    ];
    // The timer also marks that the test runs, so set it before any waiting.
    _testLevel = Timer.periodic(const Duration(milliseconds: 50), (
      timer,
    ) async {
      final level = await widget.test.level();
      if (mounted && identical(timer, _testLevel)) _level.value = level;
    });
    setState(() => _problem = null);
    unawaited(_openTest());
  }

  Future<void> _openTest() async {
    final timer = _testLevel;
    try {
      await widget.test.start(
        microphone: _find(_microphones, widget.settings.microphoneId),
        speaker: _find(_speakers, widget.settings.speakerId),
        noise: widget.settings.noise,
      );
    } on CallException catch (error) {
      if (!mounted || !identical(timer, _testLevel)) return;
      _stopTest();
      setState(() => _problem = error.message);
    }
  }

  void _stopTest() {
    _testLevel?.cancel();
    _level.value = 0;
    unawaited(widget.test.stop());
    setState(() => _testLevel = null);
  }

  void _change(VoiceSettings settings) {
    widget.onChanged(settings);
  }

  /// For what the test only looks at when it starts.
  void _changeAndStopTest(VoiceSettings settings) {
    setState(() => _problem = null);
    // Start the test again by hand, so nobody is surprised by the new speaker.
    if (_isTesting) _stopTest();
    _change(settings);
  }

  @override
  Widget build(BuildContext context) {
    final settings = widget.settings;
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        _DeviceMenu(
          label: 'Microphone',
          devices: _microphones.devices,
          chosen: settings.microphoneId,
          onChosen: (id) => _changeAndStopTest(settings.withMicrophone(id)),
        ),
        _DeviceMenu(
          label: 'Speaker',
          devices: _speakers.devices,
          chosen: settings.speakerId,
          onChosen: (id) => _changeAndStopTest(settings.withSpeaker(id)),
        ),
        if (widget.canSplitSpeakers ||
            settings.streamsSpeakerId != null ||
            settings.soundsSpeakerId != null) ...[
          _DeviceMenu(
            label: 'Streams and the soundboard',
            unchosen: _sameAsCall,
            devices: _speakers.devices,
            chosen: settings.streamsSpeakerId,
            onChosen: (id) => _change(settings.withStreamsSpeaker(id)),
          ),
          _DeviceMenu(
            label: "Null9's own sounds",
            unchosen: _sameAsCall,
            devices: _speakers.devices,
            chosen: settings.soundsSpeakerId,
            onChosen: (id) => _change(settings.withSoundsSpeaker(id)),
          ),
          Text(
            "Null9's own sounds are those for muting, joining and leaving, for "
            'recordings, and messages that are read out. When a stream begins, '
            'others may hear a little of it from your speakers for some seconds.',
            style: text.bodySmall,
          ),
        ],
        Text('Background noise', style: text.titleSmall),
        SegmentedButton<NoiseSuppression>(
          segments: const [
            ButtonSegment(
              value: NoiseSuppression.strong,
              label: Text('Remove most'),
            ),
            ButtonSegment(
              value: NoiseSuppression.builtIn,
              label: Text('Remove some'),
            ),
            ButtonSegment(value: NoiseSuppression.off, label: Text('Keep')),
          ],
          selected: {_isGentler ? NoiseSuppression.builtIn : settings.noise},
          onSelectionChanged: (choices) =>
              _changeAndStopTest(settings.withNoise(choices.first)),
        ),
        if (widget.isForMusic)
          const Text(
            'Off in this call, because the channel is for music. Your choice '
            'counts again in other channels.',
          )
        else if (_isGentler)
          const Text(
            'Removes only some while night voice is on. Your own choice, to '
            'remove most, comes back when you leave the call.',
          ),
        Text(
          'This happens on your device, before anything is sent. Removing most '
          'uses more of your processor. Where that does not work, such as on '
          'phones, Null9 removes some.',
          style: text.bodySmall,
        ),
        if (widget.callLevel == null) ...[
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              FilledButton.tonal(
                onPressed: _isTesting ? _stopTest : _startTest,
                child: Text(
                  _isTesting ? 'Stop the test' : 'Test my microphone',
                ),
              ),
              if (widget.check case (_, final check))
                OutlinedButton(
                  onPressed: () {
                    if (_isTesting) _stopTest();
                    check();
                  },
                  child: const Text('Find out why it sounds bad'),
                ),
            ],
          ),
          Text(
            _isTesting
                ? 'Say something. You hear yourself as others would.'
                : 'Plays your voice back to you. Nothing leaves this device. '
                      'Headphones work best.',
            style: text.bodySmall,
          ),
          if (widget.check case (final server, _))
            Text(
              '"Find out why it sounds bad" checks the way to $server too.',
              style: text.bodySmall,
            ),
        ],
        if (_problem case final problem?)
          Semantics(
            liveRegion: true,
            child: Text(
              problem,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        Text('Open my microphone', style: text.titleSmall),
        SegmentedButton<VoiceMode>(
          segments: [
            const ButtonSegment(
              value: VoiceMode.voiceActivation,
              label: Text('When I speak'),
            ),
            ButtonSegment(
              value: VoiceMode.pushToTalk,
              label: Text(
                widget.usesButton
                    ? 'While I hold a button'
                    : 'While I hold a key',
              ),
            ),
          ],
          selected: {settings.mode},
          onSelectionChanged: (modes) =>
              _change(settings.withMode(modes.first)),
        ),
        if (widget.usesButton && settings.mode == VoiceMode.pushToTalk)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Press once to talk, again to stop'),
            subtitle: const Text(
              'For when holding the button is hard. A screen reader always '
              'works this way.',
            ),
            value: settings.pressesOnce,
            onChanged: (once) => _change(settings.withPressesOnce(once)),
          ),
        ValueListenableBuilder(
          valueListenable: _level,
          // Inset like the slider below, so that the two can be compared.
          builder: (context, level, _) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: LinearProgressIndicator(
              value: level.clamp(0, 1),
              semanticsLabel: 'Microphone level',
            ),
          ),
        ),
        if (settings.mode == VoiceMode.voiceActivation ||
            widget.callLevel != null)
          Text(
            'During a call, Null9 checks how loud your microphone is, also '
            'while you are muted. That is why your system shows it as in use. '
            'It stays on this device.',
            style: text.bodySmall,
          ),
        if (settings.mode == VoiceMode.voiceActivation) ...[
          Slider(
            value: settings.threshold,
            label: '${(settings.threshold * 100).round()}%',
            divisions: 100,
            semanticFormatterCallback: (value) =>
                'Opens at ${(value * 100).round()} percent',
            onChanged: (value) => _change(settings.withThreshold(value)),
          ),
          ValueListenableBuilder(
            valueListenable: _level,
            builder: (context, level, _) => Text(
              level >= settings.threshold * _softPart
                  ? 'Open: others would hear this.'
                  : 'Closed. Move the slider left if this stays closed while '
                        'you speak.',
              style: text.bodySmall,
            ),
          ),
        ],
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Tell me about trouble with my microphone'),
          subtitle: Text(
            // A phone hands over the sound only after its own changes to it.
            'Once in a call, if you are too quiet'
            '${widget.usesButton ? '' : ' or distorted'}. It is checked on this '
            'device, and never while you are muted.',
          ),
          value: settings.microphoneAlerts,
          onChanged: (alerts) => _change(settings.withMicrophoneAlerts(alerts)),
        ),
        Text('What you hear', style: text.titleSmall),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Even out voices'),
          subtitle: const Text(
            'Brings quiet and loud people closer to the same volume, while they '
            'talk. Only you hear the difference, and nobody is told. The volume '
            'you set for a person still counts. Whispers, soundboards and music '
            'channels stay as they are.',
          ),
          value: settings.evenVoices,
          onChanged: (even) => _change(settings.withEvenVoices(even)),
        ),
        if (widget.appSounds case final sounds?)
          sounds
        else if (widget.sounds case final player?) ...[
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Play a sound when I mute or deafen'),
            subtitle: const Text(
              'Only you hear it, unless your microphone picks up your '
              'speakers. It also plays while another app is in front.',
            ),
            value: settings.sounds,
            onChanged: (sounds) => _change(settings.withSounds(sounds)),
          ),
          if (settings.sounds)
            ToneSettings(
              groups: ToneSettings.microphone,
              choices: settings.tones,
              onChanged: (tones) => _change(widget.settings.withTones(tones)),
              player: player,
              speakerId: settings.soundsSpeakerId ?? settings.speakerId,
            ),
          Text('Sounds for joining and leaving', style: text.titleSmall),
          Text(
            'Only you hear these too. Move a volume all the way down to turn '
            'that sound off. While you are deafened, others come and go without '
            'one.',
            style: text.bodySmall,
          ),
          ToneSettings(
            groups: ToneSettings.joining,
            choices: settings.tones,
            onChanged: (tones) => _change(widget.settings.withTones(tones)),
            player: player,
            speakerId: settings.soundsSpeakerId ?? settings.speakerId,
          ),
          if (widget.hasSigns) ...[
            Text('Sounds for raised hands', style: text.titleSmall),
            Text(
              'Only you hear it, when someone else in your call raises a hand. '
              'Move the volume all the way down to turn it off.',
              style: text.bodySmall,
            ),
            ToneSettings(
              groups: ToneSettings.signs,
              choices: settings.tones,
              onChanged: (tones) => _change(widget.settings.withTones(tones)),
              player: player,
              speakerId: settings.speakerId,
            ),
          ],
        ],
        if (widget.readySound case final playsReady?) ...[
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Play sounds for ready checks'),
            subtitle: const Text(
              'One when someone asks, and one when everyone is ready. Only you '
              'hear them, and not while you are deafened.',
            ),
            value: playsReady,
            onChanged: widget.onReadySound,
          ),
          if (widget.sounds case final player? when playsReady)
            ToneSettings(
              groups: ToneSettings.ready,
              choices: settings.tones,
              onChanged: (tones) => _change(widget.settings.withTones(tones)),
              player: player,
              speakerId: settings.soundsSpeakerId ?? settings.speakerId,
            ),
        ],
        if (widget.timerSound case final playsTimer?) ...[
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Play a sound when a timer ends'),
            subtitle: const Text(
              'Only you hear it. It also plays between the rounds of a timer, '
              'and not while you are deafened.',
            ),
            value: playsTimer,
            onChanged: widget.onTimerSound,
          ),
          if (widget.sounds case final player? when playsTimer)
            ToneSettings(
              groups: ToneSettings.timer,
              choices: settings.tones,
              onChanged: (tones) => _change(widget.settings.withTones(tones)),
              player: player,
              speakerId: settings.speakerId,
            ),
        ],
        if (widget.sounds case final player? when widget.countsByKey) ...[
          Text('Sounds for counters', style: text.titleSmall),
          Text(
            'Only you hear them, when a hotkey of yours counts, or could not. Move '
            'the volume all the way down to turn one off.',
            style: text.bodySmall,
          ),
          ToneSettings(
            groups: ToneSettings.counters,
            choices: settings.tones,
            onChanged: (tones) => _change(widget.settings.withTones(tones)),
            player: player,
            speakerId: settings.soundsSpeakerId ?? settings.speakerId,
          ),
        ],
        Text('Join sounds that people chose', style: text.titleSmall),
        Text(
          'People can choose a sound of up to 10 seconds that everyone in the '
          'voice channel hears when they join. It plays in place of "You join" '
          'or "Someone joins". Yours is under Account. Move the volume all the '
          'way down to turn these off.',
          style: text.bodySmall,
        ),
        Slider(
          value: settings.joinSounds,
          divisions: 20,
          label: _inWords(settings.joinSounds),
          semanticFormatterCallback: (value) =>
              'Volume of join sounds that people chose, ${_inWords(value)}',
          onChanged: (volume) => _change(settings.withJoinSounds(volume)),
        ),
      ],
    );
  }
}

const _sameAsCall = 'The same as the call';

String _inWords(double volume) =>
    volume == 0 ? 'Off' : '${(volume * 100).round()}%';

class _DeviceMenu extends StatelessWidget {
  const _DeviceMenu({
    required this.label,
    required this.devices,
    required this.chosen,
    required this.onChosen,
    this.unchosen = "The system's choice",
  });

  final String label;
  final List<AudioDevice> devices;
  final String? chosen;
  final ValueChanged<String?> onChosen;

  /// What choosing none is called.
  final String unchosen;

  @override
  Widget build(BuildContext context) {
    final isHere =
        chosen == null || devices.any((device) => device.id == chosen);
    return DropdownMenu<String?>(
      // The menu does not notice a new name for the same choice.
      key: ValueKey(isHere),
      label: Text(label),
      // Null is a choice of its own here, so an unplugged device shows as such.
      initialSelection: chosen,
      width: 360,
      requestFocusOnTap: false,
      onSelected: onChosen,
      dropdownMenuEntries: [
        DropdownMenuEntry(value: null, label: unchosen),
        for (final device in devices)
          if (!device.isSystemChoice)
            DropdownMenuEntry(value: device.id, label: device.name),
        if (!isHere)
          DropdownMenuEntry(value: chosen, label: 'Not connected now'),
      ],
    );
  }
}
