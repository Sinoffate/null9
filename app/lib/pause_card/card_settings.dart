import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../call/cover.dart';
import '../files/file_picker.dart';
import '../files/image_check.dart';
import '../screens/colour_dialog.dart';
import '../state/settings.dart';
import '../theme/palette.dart';
import 'card_design.dart';

/// What the pause card looks like, and whether the sound stays.
class CardSettings extends StatefulWidget {
  const CardSettings({
    super.key,
    required this.settings,
    this.picker = const SystemFilePicker(),
  });

  final Settings settings;
  final FilePicker picker;

  @override
  State<CardSettings> createState() => _CardSettingsState();
}

class _CardSettingsState extends State<CardSettings> {
  Settings get _settings => widget.settings;
  late final _words = TextEditingController(
    text: CardDesign.of(_settings).words,
  );
  String? _problem;
  bool _isPicking = false;

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    setState(() {
      _problem = null;
      _isPicking = true;
    });
    String? problem;
    try {
      final file = (await widget.picker.pick()).firstOrNull;
      if (file != null) {
        if (file.size > maxImageBytes) throw const FileSystemException();
        final bytes = BytesBuilder(copy: false);
        await file.read(maxImageBytes).forEach(bytes.add);
        await CardDesign.setPicture(_settings, bytes.takeBytes());
      }
    } on CardPictureProblem catch (error) {
      problem = error.message;
    } on FileSystemException {
      problem = 'That file could not be read, or it is too large.';
    }
    if (!mounted) return;
    setState(() {
      _problem = problem;
      _isPicking = false;
    });
  }

  Future<void> _pickColor(Color before) async {
    final keeps = await showDialog<bool>(
      context: context,
      builder: (_) => ColourDialog(
        label: 'Color of the pause card',
        colour: before,
        onChanged: (color) => CardDesign.setColor(_settings, color),
      ),
    );
    if (keeps != true) CardDesign.setColor(_settings, before);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _settings,
    builder: (context, _) {
      final muted = TextStyle(fontSize: 14, color: context.palette.muted);
      final design = CardDesign.of(_settings);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Semantics(
            header: true,
            child: Text('Pause card', style: context.palette.heading(18)),
          ),
          Text(
            'Viewers see it instead of your screen after you press "Cover". It '
            'takes a moment until the last picture of your screen is gone, and '
            'the panel then says so. What you change here shows the next time '
            'you put the card up.',
            style: muted,
          ),
          TextField(
            controller: _words,
            maxLength: CardDesign.mostLetters,
            decoration: InputDecoration(
              labelText: 'Words',
              helperText: design.picture == null
                  ? null
                  : 'Your picture shows instead of them',
            ),
            onChanged: (words) => CardDesign.setWords(_settings, words),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () => unawaited(_pickColor(design.color)),
                icon: Icon(Icons.square, color: design.color),
                label: const Text('Color'),
              ),
              OutlinedButton(
                onPressed: _isPicking ? null : () => unawaited(_pick()),
                child: Text(
                  design.picture == null ? 'Pick a picture' : 'Pick another',
                ),
              ),
              if (design.picture != null)
                OutlinedButton(
                  onPressed: () =>
                      unawaited(CardDesign.setPicture(_settings, null)),
                  child: const Text('Take the picture off'),
                ),
            ],
          ),
          if (_problem case final problem?)
            Semantics(
              liveRegion: true,
              child: Text(
                problem,
                style: TextStyle(color: context.palette.danger),
              ),
            ),
          _Preview(settings: _settings, design: design),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text(
              'Viewers still hear your computer',
              style: TextStyle(fontSize: 16),
            ),
            subtitle: Text(
              'While the card is up. Your microphone stays as it is either way.',
              style: muted,
            ),
            value: CardDesign.keepsSound(_settings),
            onChanged: (keeps) =>
                CardDesign.setKeepingSound(_settings, keeps: keeps),
          ),
        ],
      );
    },
  );
}

/// The card, small.
class _Preview extends StatefulWidget {
  const _Preview({required this.settings, required this.design});

  final Settings settings;
  final CardDesign design;

  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  late Future<Uint8List?> _picture = widget.settings.loadCardPicture();

  @override
  void didUpdateWidget(_Preview old) {
    super.didUpdateWidget(old);
    if (old.design.picture != widget.design.picture) {
      _picture = widget.settings.loadCardPicture();
    }
  }

  @override
  Widget build(BuildContext context) {
    final design = widget.design;
    return Semantics(
      image: true,
      label: 'How the pause card looks',
      child: ExcludeSemantics(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: AspectRatio(
            aspectRatio: CoverPicture.mostWidth / CoverPicture.mostHeight,
            child: ColoredBox(
              color: design.color,
              child: FutureBuilder(
                future: _picture,
                builder: (context, picture) => switch (picture.data) {
                  final png? => Image.memory(png, fit: BoxFit.contain),
                  null => FittedBox(
                    fit: BoxFit.scaleDown,
                    child: SizedBox(
                      width: 360,
                      child: Padding(
                        padding: const EdgeInsets.all(22),
                        child: Text(
                          design.words,
                          textAlign: TextAlign.center,
                          textScaler: TextScaler.noScaling,
                          style: TextStyle(
                            fontSize: 30,
                            height: 1.2,
                            color: CardDesign.textOn(design.color),
                          ),
                        ),
                      ),
                    ),
                  ),
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
