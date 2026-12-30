import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../files/file_picker.dart';
import '../files/image_check.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'make_picture.dart';
import 'person_picture.dart';

/// Where people change what others see of them.
class ProfileEditor extends StatefulWidget {
  const ProfileEditor({
    super.key,
    required this.session,
    this.picker = const SystemFilePicker(),
  });

  final Session session;
  final FilePicker picker;

  @override
  State<ProfileEditor> createState() => _ProfileEditorState();
}

class _ProfileEditorState extends State<ProfileEditor> {
  /// What the fields were last filled from.
  late Account _account = widget.session.account;
  late final _name = TextEditingController(text: _account.displayName);
  late final _about = TextEditingController(text: _account.about);

  /// What is going on, so that nothing else starts meanwhile.
  String? _busy;
  String? _pictureProblem;
  String? _textProblem;
  bool _isSaved = false;

  static const _mostAbout = 300;

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_follow);
  }

  /// Fills in what changed elsewhere, so that saving does not undo it. Keeps what the
  /// person typed.
  void _follow() {
    final (before, now) = (_account, widget.session.account);
    if (identical(before, now)) return;
    _account = now;
    if (_name.text == before.displayName) _name.text = now.displayName;
    if (_about.text == (before.about ?? '')) _about.text = now.about ?? '';
  }

  @override
  void dispose() {
    widget.session.removeListener(_follow);
    _name.dispose();
    _about.dispose();
    super.dispose();
  }

  Future<void> _do(
    String what,
    Future<void> Function() action,
    void Function(String problem) onProblem,
  ) async {
    setState(() {
      _busy = what;
      _pictureProblem = _textProblem = null;
      _isSaved = false;
    });
    String? problem;
    try {
      await action();
    } on ApiException catch (error) {
      problem = error.message;
    } on PictureProblem catch (error) {
      problem = error.message;
    } on FileSystemException {
      problem = 'That file could not be read.';
    }
    if (!mounted) return;
    setState(() {
      _busy = null;
      if (problem != null) onProblem(problem);
    });
  }

  Future<void> _pick() => _do('Getting the picture ready…', () async {
    final file = (await widget.picker.pick()).firstOrNull;
    if (file == null) return;
    if (file.size > maxImageBytes) throw PictureProblem.tooLarge;
    final bytes = BytesBuilder(copy: false);
    await file.read(null).forEach(bytes.add);
    final picture = await makePicture(bytes.takeBytes());
    if (!mounted) return;
    final isWanted = await showDialog<bool>(
      context: context,
      builder: (_) => _Question(picture),
    );
    if (isWanted != true || !mounted) return;
    setState(() => _busy = 'Sending the picture…');
    await widget.session.changeProfile((api) => api.setPicture(picture));
  }, (problem) => _pictureProblem = problem);

  Future<void> _remove() => _do(
    'Removing the picture…',
    () => widget.session.changeProfile((api) => api.removePicture()),
    (problem) => _pictureProblem = problem,
  );

  Future<void> _save() => _do('Saving…', () async {
    final session = widget.session;
    final (name, about) = (_name.text, _about.text);
    await session.changeProfile(
      (api) => api.updateMe(
        displayName: name,
        about: session.account.about == null ? null : about,
      ),
    );
    if (!mounted) return;
    _isSaved = _name.text == name && _about.text == about;
    // As the server keeps them, without spaces around them. Not in place of what the person
    // has typed since.
    if (_name.text == name) _name.text = session.account.displayName;
    if (_about.text == about) _about.text = session.account.about ?? '';
  }, (problem) => _textProblem = problem);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session,
    builder: (context, _) {
      final account = widget.session.account;
      final muted = TextStyle(fontSize: 14, color: context.palette.muted);
      // An older server knows only names.
      final hasProfiles = account.about != null;
      final isBusy = _busy != null;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          Row(
            spacing: 20,
            children: [
              PersonPicture(
                id: account.id,
                name: account.displayName,
                size: 96,
                isLarge: true,
              ),
              if (hasProfiles)
                Expanded(
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      OutlinedButton(
                        onPressed: isBusy ? null : _pick,
                        child: const Text('Choose a picture'),
                      ),
                      if (account.picture != null)
                        OutlinedButton(
                          onPressed: isBusy ? null : _remove,
                          child: const Text('Remove the picture'),
                        ),
                    ],
                  ),
                ),
            ],
          ),
          if (_pictureProblem case final problem?) Problem(problem),
          Text(
            hasProfiles
                ? 'People who share a server with you can see your picture, your '
                      'name and what you write here. A picture can move.'
                : 'This server is too old for pictures. Its owner can update it.',
            style: muted,
          ),
          LabelledField(
            label: 'Display name',
            controller: _name,
            onChanged: (_) => setState(() => _isSaved = false),
          ),
          if (hasProfiles)
            LabelledField(
              label: 'About you',
              controller: _about,
              lines: 4,
              hint: 'Anything you like, or nothing',
              // Counted as the server does.
              help: '${_about.text.runes.length} of $_mostAbout characters',
              onChanged: (_) => setState(() => _isSaved = false),
            ),
          if (_textProblem case final problem?) Problem(problem),
          Row(
            spacing: 12,
            children: [
              FilledButton(
                onPressed:
                    isBusy ||
                        _name.text.trim().isEmpty ||
                        _about.text.trim().runes.length > _mostAbout
                    ? null
                    : _save,
                child: const Text('Save'),
              ),
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Text(_busy ?? (_isSaved ? 'Saved' : ''), style: muted),
                ),
              ),
            ],
          ),
        ],
      );
    },
  );
}

/// Shows a picture as others will see it, before anyone does.
class _Question extends StatelessWidget {
  const _Question(this.picture);

  final Uint8List picture;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Use this picture?'),
    scrollable: true,
    content: SizedBox(
      width: 360,
      child: Column(
        spacing: 16,
        children: [
          ClipRRect(
            borderRadius: Avatar.cornersOf(context, 128),
            child: MediaQuery.disableAnimationsOf(context)
                ? TickerMode(enabled: false, child: _image())
                : _image(),
          ),
          const Text(
            'Null9 kept the middle of it and drew it again, without the place, time and '
            'camera that photos can hold. People who share a server with you will see it.',
            style: TextStyle(fontSize: 16),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, true),
        child: const Text('Use it'),
      ),
    ],
  );

  Widget _image() => Image.memory(
    picture,
    width: 128,
    height: 128,
    filterQuality: FilterQuality.medium,
    semanticLabel: 'Your new picture',
  );
}
