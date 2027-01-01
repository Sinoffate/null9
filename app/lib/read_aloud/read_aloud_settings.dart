import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:speech/speech.dart';

import '../api/models.dart';
import '../state/session.dart';
import 'read_aloud.dart';

/// Lets a person choose what is read to them, and how it sounds. Shows nothing to those who
/// don't try what comes after 0.5.0.
class ReadAloudSettings extends StatefulWidget {
  const ReadAloudSettings({
    super.key,
    required this.readAloud,
    required this.session,
  });

  final ReadAloud readAloud;
  final Session session;

  @override
  State<ReadAloudSettings> createState() => _ReadAloudSettingsState();
}

class _ReadAloudSettingsState extends State<ReadAloudSettings> {
  /// Null until the system has answered.
  List<SpeechVoice>? _voices;

  ReadAloud get _readAloud => widget.readAloud;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    List<SpeechVoice> voices;
    try {
      voices = await _readAloud.maker.voices();
    } on SpeechProblem {
      voices = const [];
    }
    if (mounted) setState(() => _voices = voices);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      _readAloud,
      _readAloud.choices.settings,
      widget.session,
    ]),
    builder: (context, _) {
      final choices = _readAloud.choices;
      if (!choices.isOffered) return const SizedBox.shrink();
      final voices = _voices;
      final hasNone = voices != null && voices.isEmpty;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SwitchListTile(
            title: const Text('Read messages to me'),
            subtitle: Text(
              hasNone
                  ? 'This device has no voice that works without the internet.'
                  : 'A voice on this device reads new messages in the channels you '
                        'pick. Only you hear it. Use headphones, or your microphone '
                        'may pick it up.',
            ),
            value: choices.isOn && !hasNone,
            onChanged: hasNone ? null : (on) => choices.isOn = on,
          ),
          if (choices.isOn && voices != null && !hasNone) ...[
            if (_readAloud.problem != null)
              ListTile(
                leading: const Icon(Icons.warning_amber),
                title: const Text('The voice could not read the last message'),
                subtitle: Text(
                  _readAloud.problem == SpeechProblem.tooSlow
                      ? 'It took too long. That can happen the first time after '
                            'this device started.'
                      : 'Try another voice.',
                ),
              ),
            _voice(voices),
            _slider(
              'Volume',
              value: choices.volume,
              min: 0,
              max: 1,
              label: '${(choices.volume * 100).round()}%',
              onChanged: (volume) => choices.volume = volume,
            ),
            _slider(
              'Speed',
              value: choices.speed,
              min: 0.5,
              max: 2,
              label: '${choices.speed.toStringAsFixed(1)}×',
              onChanged: (speed) => choices.speed = speed,
            ),
            if (widget.session.direct != null)
              SwitchListTile(
                title: const Text('Read private messages too'),
                subtitle: const Text(
                  'Never in streamer mode, and not from people whose request you '
                  "haven't accepted.",
                ),
                value: choices.readsPrivate,
                onChanged: (on) => choices.readsPrivate = on,
              ),
            const ListTile(
              title: Text('Channels to read'),
              subtitle: Text(
                'Without spoilers, code and addresses. It waits while someone in '
                'your call talks. When many messages come at once, it only says '
                'how many.',
              ),
            ),
            for (final server in widget.session.servers)
              ..._channels(
                server.name,
                widget.session.textChannelsOf(server.id),
              ),
          ],
        ],
      );
    },
  );

  Widget _voice(List<SpeechVoice> voices) {
    final choices = _readAloud.choices;
    final chosen = voices.any((voice) => voice.id == choices.voiceId)
        ? choices.voiceId
        : null;
    return ListTile(
      title: const Text('Voice'),
      subtitle: DropdownButton<String?>(
        isExpanded: true,
        value: chosen,
        items: [
          const DropdownMenuItem(child: Text("The system's choice")),
          for (final voice in voices)
            DropdownMenuItem(
              value: voice.id,
              child: Text(
                '${voice.name} (${voice.language})',
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: (id) => choices.voiceId = id,
      ),
      trailing: TextButton(
        onPressed: () => unawaited(_readAloud.tryVoice()),
        child: const Text('Try it'),
      ),
    );
  }

  Widget _slider(
    String title, {
    required double value,
    required double min,
    required double max,
    required String label,
    required ValueChanged<double> onChanged,
  }) => ListTile(
    title: Text('$title: $label'),
    subtitle: Slider(
      value: value,
      min: min,
      max: max,
      divisions: ((max - min) * 10).round(),
      label: label,
      semanticFormatterCallback: (_) => '$title: $label',
      onChanged: onChanged,
    ),
  );

  Iterable<Widget> _channels(String server, Iterable<Channel> channels) sync* {
    if (channels.isEmpty) return;
    yield Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Text(server, style: Theme.of(context).textTheme.titleSmall),
    );
    final choices = _readAloud.choices;
    for (final channel in channels) {
      yield CheckboxListTile(
        dense: true,
        title: Text('#${channel.name}'),
        value: choices.reads(channel.id),
        onChanged: (on) => choices.setReads(channel.id, isOn: on ?? false),
      );
    }
  }
}
