import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:voice_messages/voice_messages.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../picture_words/sent_words.dart';
import '../profiles/person_picture.dart';
import '../screens/menu_gestures.dart';
import '../screens/menu_parts.dart';
import '../screens/parts.dart' show Problem, dayInWords;
import '../sound_packs/pack_card.dart';
import '../sound_packs/sound_pack.dart';
import '../sound_packs/sound_packs.dart';
import '../theme/palette.dart';
import '../theme/theme_file.dart';
import '../theme_sharing/theme_attachment.dart';
import '../theme_sharing/theme_card.dart';
import '../theme_sharing/theme_loader.dart';
import '../voice_messages/voice_controls.dart';
import '../voice_messages/voice_file.dart';
import '../voice_messages/voice_player.dart';
import '../voice_messages/voice_message_scope.dart';
import 'file_saver.dart';
import 'file_source.dart';
import 'file_settings.dart';
import 'image_check.dart';
import 'line_link.dart';
import 'picture_motion.dart';
import 'shared_picture.dart';
import 'text_files.dart';
import 'text_preview.dart';

/// The size of a file, as people say it.
String sizeText(int bytes) {
  const units = ['KB', 'MB', 'GB', 'TB'];
  if (bytes < 1000) return bytes == 1 ? '1 byte' : '$bytes bytes';
  var size = bytes / 1000;
  var unit = 0;
  while (size >= 999.5 && unit < units.length - 1) {
    size /= 1000;
    unit++;
  }
  return '${size < 9.95 ? size.toStringAsFixed(1) : size.round()} ${units[unit]}';
}

/// Such as "1 file" or "4,912 files".
String filesText(int count) {
  final digits = '$count'.replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+$)'),
    (_) => ',',
  );
  return count == 1 ? '1 file' : '$digits files';
}

/// Whether a file calls itself a picture that is small enough to load. Only its content
/// proves that it is one.
bool mayBePicture(SharedFile file) =>
    isNamedLikePicture(name: file.name, size: file.size);

bool isNamedLikePicture({required String name, required int size}) =>
    size <= maxImageBytes &&
    const {
      'jpg',
      'jpeg',
      'png',
      'gif',
      'webp',
    }.contains(name.split('.').last.toLowerCase());

/// The shape of [file] if it is a picture to cover, else null.
PictureShape? spoilerShape(BuildContext context, SharedFile file) =>
    FileSettings.of(context)?.triesLater ?? false ? file.spoiler : null;

/// The files that came with a message. Pictures, themes, sound packs, text and voice
/// messages show as what they are.
class FileList extends StatelessWidget {
  const FileList({
    super.key,
    required this.api,
    required this.files,
    this.author,
    this.linkTo,
    this.saver = const SystemFileSaver(),
    this.words,
  });

  final FileSource api;
  final List<SharedFile> files;

  /// Makes a link to a line of a text file. Null if there are none here.
  final LineLink Function(SharedFile file, int line)? linkTo;

  /// The name of whoever shared them.
  final String? author;

  final FileSaver saver;

  /// Leads to the words in the pictures. Null where the server has none.
  final SentWords? words;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 8,
    children: [
      for (final file in files)
        if (file.isCleared)
          _ClearedFile(file)
        else if (file.isGone)
          FileRow(file, note: 'No longer on the server')
        else if (mayBePicture(file))
          if (spoilerShape(context, file) case final shape?)
            _HiddenPicture(
              key: ValueKey(file.id),
              shape: shape,
              api: api,
              file: file,
              saver: saver,
              author: author,
              words: words,
            )
          else
            _Picture(
              key: ValueKey(file.id),
              api: api,
              file: file,
              saver: saver,
              author: author,
              words: FileSettings.of(context)?.triesLater ?? false
                  ? words
                  : null,
            )
        else if (mayBeTheme(file))
          _Theme(key: ValueKey(file.id), api: api, file: file, saver: saver)
        else if ((
              mayBeSoundPack(name: file.name, size: file.size),
              SoundPackScope.of(context),
            )
            case (true, final packs?))
          PackCard(
            key: ValueKey(file.id),
            packs: packs,
            api: api,
            id: file.id,
            read: () => api.readFile(file.id, limit: largestSoundPack),
            name: file.name.substring(
              0,
              file.name.length - soundPackEnding.length - 1,
            ),
            from: author,
            save: SaveFileButton(api, file, saver: saver),
          )
        else if ((claimedLength(file), VoiceMessageScope.of(context)) case (
          final length?,
          final voice?,
        ))
          _Voice(
            key: ValueKey(file.id),
            api: api,
            file: file,
            saver: saver,
            claimed: length,
            author: author,
            player: voice.player,
          )
        else if (mayBeText(api, file) && FileSettings.showsText(context))
          TextPreview(
            key: ValueKey(file.id),
            api: api,
            file: file,
            linkTo: linkTo,
            save: SaveFileButton(api, file, saver: saver),
          )
        else
          FileRow(
            file,
            note: switch (file.loadBy) {
              final day? when day.isAfter(DateTime.now()) =>
                'Save it before ${dayInWords(day)}',
              _? => 'No longer on the server. Another device may have it',
              null => null,
            },
            save: SaveFileButton(api, file, saver: saver),
          ),
    ],
  );
}

/// Where a file was that someone cleared.
class _ClearedFile extends StatelessWidget {
  const _ClearedFile(this.file);

  final SharedFile file;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      constraints: const BoxConstraints(maxWidth: 420, minHeight: 56),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        border: Border.all(color: palette.line),
        borderRadius: palette.corners,
      ),
      child: Row(
        spacing: 12,
        children: [
          Icon(Icons.auto_delete_outlined, color: palette.muted),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'This file was cleared to save space',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                Text(
                  '${file.name}, ${sizeText(file.size)}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14, color: palette.muted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A file as its name and size.
class FileRow extends StatelessWidget {
  const FileRow(this.file, {super.key, this.save, this.note, this.action});

  final SharedFile file;
  final Widget? save;
  final String? note;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      constraints: const BoxConstraints(maxWidth: 420, minHeight: 56),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: palette.panel,
        border: Border.all(color: palette.line),
        borderRadius: palette.corners,
      ),
      child: Row(
        spacing: 12,
        children: [
          Icon(Icons.insert_drive_file_outlined, color: palette.muted),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(file.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                Text(
                  [sizeText(file.size), ?note].join('. '),
                  style: TextStyle(fontSize: 14, color: palette.muted),
                ),
              ],
            ),
          ),
          ?action,
          ?save,
        ],
      ),
    );
  }
}

/// Asks where to save [file], saves it there and says how that went.
Future<void> saveFile(
  BuildContext context,
  FileSource api,
  SharedFile file, {
  FileSaver saver = const SystemFileSaver(),
  void Function(int received)? onProgress,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  String? result;
  try {
    final isSaved = await saver.save(
      file.name,
      (target) => api.downloadFile(
        file.id,
        target,
        size: file.size,
        onProgress: onProgress,
      ),
    );
    if (isSaved) result = '${file.name} is saved.';
  } on ApiException catch (error) {
    result = '${file.name} was not saved. ${error.message}';
  } on IOException {
    result = '${file.name} could not be saved there.';
  }
  if (result != null) {
    messenger.showSnackBar(SnackBar(content: Text(result)));
  }
}

/// Shows a picture across the whole window.
Future<void> showLargePicture(
  BuildContext context,
  FileSource api,
  SharedFile file, {
  FileSaver saver = const SystemFileSaver(),
  void Function(BuildContext context)? showWords,
}) => showDialog<void>(
  context: context,
  builder: (_) => _LargePicture(
    api: api,
    file: file,
    save: SaveFileButton(api, file, saver: saver),
    showWords: showWords,
  ),
);

/// Saves a file, and shows how far it is.
class SaveFileButton extends StatefulWidget {
  const SaveFileButton(
    this.api,
    this.file, {
    super.key,
    this.saver = const SystemFileSaver(),
  });

  final FileSource api;
  final SharedFile file;
  final FileSaver saver;

  @override
  State<SaveFileButton> createState() => _SaveFileButtonState();
}

class _SaveFileButtonState extends State<SaveFileButton> {
  bool _isBusy = false;
  double _progress = 0;

  Future<void> _save() async {
    final file = widget.file;
    setState(() {
      _isBusy = true;
      _progress = 0;
    });
    await saveFile(
      context,
      widget.api,
      file,
      saver: widget.saver,
      onProgress: (received) {
        if (mounted) setState(() => _progress = received / file.size);
      },
    );
    if (mounted) setState(() => _isBusy = false);
  }

  @override
  Widget build(BuildContext context) => _isBusy
      ? SizedBox.square(
          dimension: 48,
          child: Center(
            child: SizedBox.square(
              dimension: 24,
              child: CircularProgressIndicator(
                value: _progress > 0 ? _progress.clamp(0, 1) : null,
                semanticsLabel: 'Saving ${widget.file.name}',
              ),
            ),
          ),
        )
      : IconButton(
          tooltip: 'Save ${widget.file.name}',
          icon: const Icon(Icons.download_outlined),
          onPressed: () => unawaited(_save()),
        );
}

/// It comes with the next release.
bool _controlsMotion(BuildContext context) =>
    ProfileScope.of(context)?.notifier?.triesNext ?? false;

class _Picture extends StatefulWidget {
  const _Picture({
    super.key,
    required this.api,
    required this.file,
    required this.saver,
    required this.author,
    required this.words,
    this.isWanted = false,
  });

  final FileSource api;
  final SharedFile file;
  final FileSaver saver;
  final String? author;
  final SentWords? words;

  /// Whether the person asked for it already.
  final bool isWanted;

  @override
  State<_Picture> createState() => _PictureState();
}

const _width = 400.0, _height = 300.0;

class _PictureState extends State<_Picture> {
  /// How often the person asked for it.
  late int _asked = widget.isWanted ? 1 : 0;

  void _ask() => setState(() => _asked++);

  final _menu = MenuController();
  final _anchor = GlobalKey();

  /// Shows the words in the picture. Null if there are none.
  void Function(BuildContext context)? get _showWords => switch (widget.words) {
    final words? when widget.file.hasWords => (context) => unawaited(
      showSentWords(
        context,
        words: words,
        fileId: widget.file.id,
        author: widget.author,
      ),
    ),
    _ => null,
  };

  Future<void> _save() =>
      saveFile(context, widget.api, widget.file, saver: widget.saver);

  @override
  Widget build(BuildContext context) {
    final picture = _picture(context);
    final isFound = widget.words?.found.contains(widget.file.id) ?? false;
    if (!isFound) return picture;
    final colour = context.palette.muted;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        picture,
        Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [
            Icon(Icons.document_scanner_outlined, size: 16, color: colour),
            Flexible(
              child: Text(
                'Found in a picture',
                style: TextStyle(fontSize: 14, color: colour),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// A menu for a picture with words.
  Widget _withMenu(Widget picture) {
    final showWords = _showWords;
    if (showWords == null) return picture;
    return MenuGestures(
      onOpen: (position) {
        final box = _anchor.currentContext!.findRenderObject()! as RenderBox;
        _menu.open(position: box.globalToLocal(position));
      },
      child: MenuAnchor(
        key: _anchor,
        controller: _menu,
        menuChildren: [
          MenuRow(
            icon: Icons.download_outlined,
            text: 'Save the picture',
            onPressed: () => unawaited(_save()),
          ),
          MenuRow(
            icon: Icons.document_scanner_outlined,
            text: 'Words in this picture',
            onPressed: () => showWords(context),
          ),
        ],
        child: picture,
      ),
    );
  }

  Widget _picture(BuildContext context) {
    final file = widget.file;
    final save = SaveFileButton(widget.api, file, saver: widget.saver);
    if (!FileSettings.loadsPictures(context) && _asked == 0) {
      return FileRow(
        file,
        save: save,
        action: TextButton(onPressed: _ask, child: const Text('Show')),
      );
    }
    final palette = context.palette;
    final pixels = MediaQuery.devicePixelRatioOf(context);
    final picture = SharedPicture(
      widget.api,
      file.id,
      maxSide: (_width * pixels).round(),
    );
    Widget show(Widget? button) => Image(
      // A new key makes it load again.
      key: ValueKey(_asked),
      image: picture,
      excludeFromSemantics: true,
      errorBuilder: (context, error, _) => error is ApiException
          ? FileRow(
              file,
              save: save,
              note: error.message,
              action: TextButton(
                onPressed: _ask,
                child: const Text('Try again'),
              ),
            )
          : FileRow(file, save: save, note: 'This picture can’t be shown.'),
      frameBuilder: (context, image, frame, _) {
        if (frame == null) {
          return Semantics(
            label: 'Loading the picture ${file.name}',
            child: Container(
              width: _width * 0.6,
              height: _height * 0.6,
              decoration: BoxDecoration(
                color: palette.panel,
                borderRadius: palette.corners,
              ),
            ),
          );
        }
        final isMoving = button != null && picture.isMoving;
        final showWords = _showWords;
        final shown = _withMenu(
          Semantics(
            label: showWords == null
                ? 'Picture ${file.name}. Open larger'
                : 'Picture ${file.name}, with words. Open larger',
            button: true,
            child: Material(
              color: palette.panel,
              borderRadius: palette.corners,
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => showLargePicture(
                  context,
                  widget.api,
                  file,
                  saver: widget.saver,
                  showWords: showWords,
                ),
                child: Padding(
                  // Leaves room to see that it has the focus.
                  padding: const EdgeInsets.all(3),
                  child: ConstrainedBox(
                    // Even a picture one pixel wide can be pressed.
                    constraints: BoxConstraints(
                      // With room beside the button.
                      minWidth: isMoving ? 96 : 48,
                      minHeight: 48,
                      maxWidth: _width,
                      maxHeight: _height,
                    ),
                    child: image,
                  ),
                ),
              ),
            ),
          ),
        );
        if (!isMoving) return shown;
        return Stack(
          children: [
            shown,
            Positioned(left: 3, bottom: 3, child: button),
          ],
        );
      },
    );
    return _controlsMotion(context)
        ? PictureMotionControl(builder: (_, button) => show(button))
        : show(null);
  }
}

/// A picture that nobody sees, or loads, before they ask for it. Its name stays hidden too.
class _HiddenPicture extends StatefulWidget {
  const _HiddenPicture({
    super.key,
    required this.shape,
    required this.api,
    required this.file,
    required this.saver,
    required this.author,
    required this.words,
  });

  final PictureShape shape;
  final FileSource api;
  final SharedFile file;
  final FileSaver saver;
  final String? author;
  final SentWords? words;

  @override
  State<_HiddenPicture> createState() => _HiddenPictureState();
}

class _HiddenPictureState extends State<_HiddenPicture> {
  bool _isOpen = false;

  void _toggle() => setState(() => _isOpen = !_isOpen);

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, room) => _build(context, room.maxWidth));

  Widget _build(BuildContext context, double room) {
    final palette = context.palette;
    final (:width, :height) = widget.shape;
    final scale = [
      1.0,
      min(_width, room) / width,
      _height / height,
    ].reduce(min);
    final size = Size(width * scale, height * scale);
    if (_isOpen) {
      final picture = _Picture(
        api: widget.api,
        file: widget.file,
        saver: widget.saver,
        author: widget.author,
        words: widget.words,
        isWanted: true,
      );
      final hide = FilledButton.icon(
        autofocus: true,
        style: FilledButton.styleFrom(
          backgroundColor: palette.main,
          foregroundColor: palette.text,
        ),
        icon: const Icon(Icons.visibility_off_outlined),
        label: const Text('Hide'),
        onPressed: _toggle,
      );
      // Over a small picture, nothing of it would be left to see.
      return size.width < 200 || size.height < 100
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [picture, hide],
            )
          : Stack(
              children: [
                picture,
                Positioned(top: 8, right: 8, child: hide),
              ],
            );
    }
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Container(
        constraints: BoxConstraints(
          minWidth: max(size.width, 180),
          maxWidth: _width,
          minHeight: max(size.height, 100),
        ),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: palette.spoiler,
          borderRadius: palette.corners,
        ),
        child: IntrinsicWidth(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [
                  Icon(
                    Icons.visibility_off_outlined,
                    size: 20,
                    color: Palette.signOn(palette.spoiler, palette.text),
                  ),
                  Flexible(
                    child: Text(
                      'Spoiler, ${sizeText(widget.file.size)}',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: Palette.signOn(palette.spoiler, palette.text),
                      ),
                    ),
                  ),
                ],
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: palette.main,
                  foregroundColor: palette.text,
                ),
                onPressed: _toggle,
                child: const Text('Show the picture'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Theme extends StatelessWidget {
  const _Theme({
    super.key,
    required this.api,
    required this.file,
    required this.saver,
  });

  final FileSource api;
  final SharedFile file;
  final FileSaver saver;

  @override
  Widget build(BuildContext context) {
    final save = SaveFileButton(api, file, saver: saver);
    return ThemeLoader(
      api: api,
      id: file.id,
      read: () => api.readFile(file.id, limit: largestThemeFile),
      builder: (theme, wait) => theme != null
          ? ThemeCard(theme: theme, note: 'Theme', actions: [save])
          : FileRow(file, save: save, note: wait.note, action: wait.action),
    );
  }
}

/// Loads only when the person plays it.
class _Voice extends StatefulWidget {
  const _Voice({
    super.key,
    required this.api,
    required this.file,
    required this.saver,
    required this.claimed,
    required this.author,
    required this.player,
  });

  final FileSource api;
  final SharedFile file;
  final FileSaver saver;
  final Duration claimed;
  final String? author;
  final VoicePlayer player;

  @override
  State<_Voice> createState() => _VoiceState();
}

class _VoiceState extends State<_Voice> {
  String? _problem;
  bool _isOther = false;

  /// Keeps it for as long as it is on screen.
  late VoiceMessage? _message = loadedVoice(widget.api, widget.file.id);

  Future<VoiceMessage?> _load() async {
    setState(() => _problem = null);
    try {
      final message = await loadVoice(widget.api, widget.file.id);
      if (!mounted) return null;
      setState(() {
        _message = message;
        _isOther = message == null;
      });
      return message;
    } on ApiException catch (error) {
      if (mounted) setState(() => _problem = error.message);
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final file = widget.file;
    final palette = context.palette;
    if (_isOther) {
      return FileRow(
        file,
        save: SaveFileButton(widget.api, file, saver: widget.saver),
        note: 'This voice message can\'t be played.',
      );
    }
    final length = lengthInWords(_message?.length ?? widget.claimed);
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: switch (widget.author) {
        final author? => 'Voice message from $author, $length',
        null => 'Voice message, $length',
      },
      child: Container(
        constraints: const BoxConstraints(maxWidth: 400),
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: palette.panel,
          borderRadius: palette.corners,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            VoiceControls(
              player: widget.player,
              id: file.id,
              message: _message,
              claimed: widget.claimed,
              load: _load,
            ),
            if (_problem case final problem?)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: Problem('It was not loaded. $problem'),
              ),
          ],
        ),
      ),
    );
  }
}

/// A picture across the whole window. Two fingers or the mouse wheel zoom in.
class _LargePicture extends StatelessWidget {
  const _LargePicture({
    required this.api,
    required this.file,
    required this.save,
    required this.showWords,
  });

  final FileSource api;
  final SharedFile file;
  final Widget save;

  /// Null for a picture without words.
  final void Function(BuildContext context)? showWords;

  Widget _show(Widget? button) {
    final picture = SharedPicture(api, file.id, maxSide: 4096);
    return Image(
      image: picture,
      semanticLabel: 'Picture ${file.name}',
      errorBuilder: (_, _, _) => const Text('This picture can’t be shown.'),
      frameBuilder: (_, image, _, _) => Stack(
        fit: StackFit.expand,
        children: [
          InteractiveViewer(maxScale: 8, child: Center(child: image)),
          if (button != null && picture.isMoving)
            Positioned(left: 12, bottom: 12, child: button),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Dialog.fullscreen(
    backgroundColor: context.palette.main,
    child: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 8, 8),
          child: Row(
            children: [
              Expanded(child: Text(file.name, overflow: TextOverflow.ellipsis)),
              if (showWords case final showWords?)
                IconButton(
                  tooltip: 'Words in this picture',
                  icon: const Icon(Icons.document_scanner_outlined),
                  onPressed: () => showWords(context),
                ),
              save,
              IconButton(
                autofocus: true,
                tooltip: 'Close',
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
        ),
        Expanded(
          child: _controlsMotion(context)
              ? PictureMotionControl(builder: (_, button) => _show(button))
              : _show(null),
        ),
      ],
    ),
  );
}
