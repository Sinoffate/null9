import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import 'parts.dart';

/// The server's name, how much people may send when they share a screen, and whether they
/// may record calls.
class ServerPage extends StatefulWidget {
  const ServerPage({super.key, required this.session});

  final Session session;

  @override
  State<ServerPage> createState() => _ServerPageState();
}

/// The choice of a limit, or of none, that is not saved yet.
typedef _Choice = (int?,);

class _ServerPageState extends State<ServerPage> {
  late String _savedName = _server.name;
  late final _name = TextEditingController(text: _savedName);

  // Null for what the person did not touch, so that it follows the server.
  _Choice? _height;
  _Choice? _rate;
  _Choice? _speed;
  bool? _mayRecord;
  bool _isBusy = false;

  ServerDetails get _server => widget.session.server!;

  @override
  void didUpdateWidget(ServerPage old) {
    super.didUpdateWidget(old);
    final name = _server.name;
    if (_name.text == _savedName && name != _savedName) _name.text = name;
    _savedName = name;
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save(
    String? name,
    ScreenLimits? limits,
    bool? mayRecord,
  ) async {
    final session = widget.session;
    setState(() => _isBusy = true);
    final isDone = await attempt(
      context,
      session,
      () => session.api.permissions.updateServer(
        session.serverId!,
        name: name,
        screenLimits: limits,
        isRecordingAllowed: mayRecord,
      ),
    );
    if (!mounted) return;
    setState(() {
      _isBusy = false;
      if (isDone) {
        _height = _rate = _speed = null;
        _mayRecord = null;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final saved = _server.screenLimits;
    final limits = ScreenLimits(
      maxHeight: (_height ?? (saved.maxHeight,)).$1,
      maxFps: (_rate ?? (saved.maxFps,)).$1,
      maxKbps: (_speed ?? (saved.maxKbps,)).$1,
    );
    final name = _name.text.trim();
    final isRenamed = name != _server.name;
    final isLimited = limits != saved;
    final mayRecord = _mayRecord ?? _server.isRecordingAllowed;
    final isRecordingChanged = mayRecord != _server.isRecordingAllowed;
    final maySave =
        !_isBusy &&
        name.isNotEmpty &&
        (isRenamed || isLimited || isRecordingChanged);
    return Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 20,
          children: [
            LabelledField(
              label: 'Server name',
              controller: _name,
              onChanged: (_) => setState(() {}),
            ),
            const SectionTitle('Limits for shared screens'),
            const Muted(
              'These spare the connection of the machine that runs this server. '
              'They also apply to screens that are being shared now. Each app '
              'lowers what it sends by itself, so an app that someone changed '
              'could ignore them.',
            ),
            _LimitMenu(
              label: 'Largest picture',
              choices: const [480, 720, 1080, 1440, 2160],
              chosen: limits.maxHeight,
              inWords: (lines) => '${lines}p',
              onChosen: (lines) => setState(() => _height = (lines,)),
            ),
            _LimitMenu(
              label: 'Most frames per second',
              choices: const [15, 30, 60, 120],
              chosen: limits.maxFps,
              inWords: (rate) => '$rate',
              onChosen: (rate) => setState(() => _rate = (rate,)),
            ),
            _LimitMenu(
              label: 'Fastest for each shared screen',
              choices: const [2500, 5000, 10000, 20000, 50000],
              chosen: limits.maxKbps,
              inWords: _megabits,
              onChosen: (rate) => setState(() => _speed = (rate,)),
            ),
            const SectionTitle('Recording'),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Ask people not to record calls'),
              subtitle: const Text(
                'Null9 then refuses to start a recording. Someone with a changed '
                'app, or another program, can still record a call without anyone '
                'seeing it.',
              ),
              value: !mayRecord,
              onChanged: (ask) => setState(() => _mayRecord = !ask),
            ),
            FilledButton(
              onPressed: maySave
                  ? () => _save(
                      isRenamed ? name : null,
                      isLimited ? limits : null,
                      isRecordingChanged ? mayRecord : null,
                    )
                  : null,
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }
}

String _megabits(int kbps) {
  final whole = kbps % 1000 == 0;
  return '${whole ? kbps ~/ 1000 : kbps / 1000} megabits per second';
}

class _LimitMenu extends StatelessWidget {
  const _LimitMenu({
    required this.label,
    required this.choices,
    required this.chosen,
    required this.inWords,
    required this.onChosen,
  });

  final String label;
  final List<int> choices;
  final int? chosen;
  final String Function(int value) inWords;
  final ValueChanged<int?> onChosen;

  @override
  Widget build(BuildContext context) {
    // Another app may have set one that is not offered here.
    final all = {...choices, ?chosen}.toList()..sort();
    return InputDecorator(
      decoration: InputDecoration(labelText: label),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<int?>(
          value: chosen,
          isExpanded: true,
          isDense: true,
          items: [
            const DropdownMenuItem(value: null, child: Text('No limit')),
            for (final value in all)
              DropdownMenuItem(value: value, child: Text(inWords(value))),
          ],
          onChanged: onChosen,
        ),
      ),
    );
  }
}
