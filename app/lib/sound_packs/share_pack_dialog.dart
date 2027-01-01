import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../permissions/parts.dart' show problemText;
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import '../theme/theme_file.dart';
import '../theme_sharing/share_theme_dialog.dart';
import 'pack_choices.dart';
import 'server_packs.dart';
import 'sound_pack.dart';
import 'sound_packs.dart';

/// Shares the sounds that the person uses. Answers whether they did.
Future<bool> showSharePack(
  BuildContext context, {
  required SoundPacks packs,
  required ServerDetails? server,
  bool onServer = false,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) =>
          _ShareDialog(packs: packs, server: server, onServer: onServer),
    ) ??
    false;

enum _Place {
  channel('Post'),
  server('Share'),
  file('Save');

  const _Place(this.action);

  final String action;
}

class _ShareDialog extends StatefulWidget {
  const _ShareDialog({
    required this.packs,
    required this.server,
    required this.onServer,
  });

  final SoundPacks packs;
  final ServerDetails? server;

  /// Whether the list of the server is chosen at first.
  final bool onServer;

  @override
  State<_ShareDialog> createState() => _ShareDialogState();
}

class _ShareDialogState extends State<_ShareDialog> {
  Session get _session => widget.packs.session;
  late final _tones = widget.packs.voice.settings.tones;
  late final _shared = tonesToShare(_tones);
  late final _channels = channelsForThemes(_session);
  late Channel? _channel =
      _channels
          .where((channel) => channel.id == _session.channel?.id)
          .firstOrNull ??
      _channels.firstOrNull;

  late final _places = [
    if (_channels.isNotEmpty) _Place.channel,
    if (widget.server case final server? when mayKeepPacks(server))
      _Place.server,
    _Place.file,
  ];
  late _Place _place = widget.onServer && _places.contains(_Place.server)
      ? _Place.server
      : _places.first;

  late final _name = TextEditingController(
    text: switch (widget.packs.voice.settings.pack) {
      final pack? when pack.isIn(_tones) => pack.name,
      _ => '',
    },
  );
  String? _nameProblem;

  /// A sound that nobody can share. The person has to choose another one first.
  SoundPackException? _bad;

  bool _isBusy = true;
  String? _problem;

  @override
  void initState() {
    super.initState();
    if (_shared.isNotEmpty) unawaited(_check());
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    try {
      await packOf('x', _tones, widget.packs.own);
    } on SoundPackException catch (problem) {
      _bad = problem;
    }
    if (mounted) setState(() => _isBusy = false);
  }

  Future<void> _share() async {
    final messenger = ScaffoldMessenger.of(context);
    final name = _name.text.trim();
    final nameProblem = themeNameProblem(name, of: 'sound pack');
    setState(() {
      _nameProblem = nameProblem;
      _problem = null;
      _isBusy = nameProblem == null;
    });
    if (nameProblem != null) return;
    try {
      final file = await packOf(name, _tones, widget.packs.own);
      if (!mounted) return;
      String? done;
      switch (_place) {
        case _Place.channel:
          postInChannel(
            messenger,
            _session,
            _channel!,
            soundPackAttachment(name, file),
            what: name,
          );
        case _Place.server:
          final api = _session.api;
          final server = widget.server!;
          if (await api.serverSoundPacks(server.id) == null) {
            throw const SoundPackException(tooOldForPacks);
          }
          await api.shareSoundPack(server.id, file);
          done = '$name is in the list of ${server.name}.';
        case _Place.file:
          if (await widget.packs.files.save(soundPackFileName(name), file)) {
            done = '$name is saved as a file.';
          } else {
            if (mounted) setState(() => _isBusy = false);
            return;
          }
      }
      if (done != null && messenger.mounted) {
        messenger
          ..clearSnackBars()
          ..showSnackBar(SnackBar(content: Text(done)));
      }
      if (mounted) Navigator.pop(context, true);
      return;
    } on SoundPackException catch (error) {
      _problem = [?error.title, error.message].join('. ');
    } on ApiException catch (error) {
      _problem = problemText(_session, error);
    }
    if (mounted) setState(() => _isBusy = false);
  }

  Widget _heading(String text) =>
      Text(text, style: TextStyle(fontSize: 14, color: context.palette.text));

  List<Widget> _form(BuildContext context) {
    final palette = context.palette;
    return [
      TextField(
        controller: _name,
        maxLength: 40,
        decoration: InputDecoration(
          labelText: 'Name',
          errorText: _nameProblem,
          errorMaxLines: 3,
          counterText: '',
        ),
        onChanged: (_) {
          if (_nameProblem != null) setState(() => _nameProblem = null);
        },
      ),
      _heading('In it, because you changed them'),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final tone in _shared)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: palette.selection,
                borderRadius: palette.corners,
              ),
              child: Text(tone.title, style: const TextStyle(fontSize: 14)),
            ),
        ],
      ),
      if (_bad case final bad?)
        Note(
          title: switch (bad.title) {
            final title? => '$title.',
            null => null,
          },
          text: bad.message,
        ),
      _heading('Where'),
      RadioGroup<_Place>(
        groupValue: _place,
        onChanged: (place) => setState(() => _place = place!),
        child: Column(
          children: [
            for (final place in _places)
              RadioListTile<_Place>(
                value: place,
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(switch (place) {
                  _Place.channel => 'Post it in a channel',
                  _Place.server =>
                    'Keep it on ${widget.server!.name}, for everyone',
                  _Place.file => 'Save it as a file',
                }, style: const TextStyle(fontSize: 16)),
              ),
          ],
        ),
      ),
      if (_place == _Place.channel)
        DropdownButtonFormField<Channel>(
          initialValue: _channel,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Channel'),
          items: [
            for (final channel in _channels)
              DropdownMenuItem(
                value: channel,
                child: Text(
                  '#${channel.name}',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (channel) => _channel = channel,
        ),
      Text(
        'Only share sounds that you may pass on. The names of your files are not in it.',
        style: TextStyle(fontSize: 14, color: palette.muted),
      ),
      if (_problem case final problem?) Problem(problem),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final hasNothing = _shared.isEmpty;
    return AlertDialog(
      title: const Text('Share your sounds'),
      scrollable: true,
      content: SizedBox(
        width: 470,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: hasNothing
              ? const [
                  Text(
                    'You use only the original sounds. Choose files of your own for some '
                    'of them first.',
                  ),
                ]
              : _form(context),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(hasNothing ? 'Close' : 'Cancel'),
        ),
        if (!hasNothing)
          FilledButton(
            onPressed: _isBusy || _bad != null
                ? null
                : () => unawaited(_share()),
            child: Text(_place.action),
          ),
      ],
    );
  }
}
