import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../theme/look.dart';
import '../theme/palette.dart';
import '../theme/theme_file.dart';
import '../theme_sharing/theme_attachment.dart';
import '../theme_sharing/theme_card.dart';
import 'file_saver.dart';
import 'file_settings.dart';
import 'image_check.dart';
import 'shared_picture.dart';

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

/// Whether a file calls itself a picture that is small enough to load. Only its content
/// proves that it is one.
bool mayBePicture(SharedFile file) =>
    file.size <= maxImageBytes &&
    const {
      'jpg',
      'jpeg',
      'png',
      'gif',
      'webp',
    }.contains(file.name.split('.').last.toLowerCase());

/// The files that came with a message. Pictures and themes show as they are.
class FileList extends StatelessWidget {
  const FileList({
    super.key,
    required this.api,
    required this.files,
    this.saver = const SystemFileSaver(),
  });

  final Null9Api api;
  final List<SharedFile> files;

  final FileSaver saver;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 8,
    children: [
      for (final file in files)
        if (mayBePicture(file))
          _Picture(key: ValueKey(file.id), api: api, file: file, saver: saver)
        else if (mayBeTheme(file))
          _Theme(key: ValueKey(file.id), api: api, file: file, saver: saver)
        else
          _FileRow(file, save: _SaveButton(api, file, saver)),
    ],
  );
}

class _FileRow extends StatelessWidget {
  const _FileRow(this.file, {required this.save, this.note, this.action});

  final SharedFile file;
  final Widget save;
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
          save,
        ],
      ),
    );
  }
}

/// Saves a file, and shows how far it is.
class _SaveButton extends StatefulWidget {
  const _SaveButton(this.api, this.file, this.saver);

  final Null9Api api;
  final SharedFile file;
  final FileSaver saver;

  @override
  State<_SaveButton> createState() => _SaveButtonState();
}

class _SaveButtonState extends State<_SaveButton> {
  bool _isBusy = false;
  double _progress = 0;

  Future<void> _save() async {
    final messenger = ScaffoldMessenger.of(context);
    final file = widget.file;
    setState(() {
      _isBusy = true;
      _progress = 0;
    });
    String? result;
    try {
      final isSaved = await widget.saver.save(
        file.name,
        (target) => widget.api.downloadFile(
          file.id,
          target,
          size: file.size,
          onProgress: (received) {
            if (mounted) setState(() => _progress = received / file.size);
          },
        ),
      );
      if (isSaved) result = '${file.name} is saved.';
    } on ApiException catch (error) {
      result = '${file.name} was not saved. ${error.message}';
    } on IOException {
      result = '${file.name} could not be saved there.';
    }
    if (mounted) setState(() => _isBusy = false);
    if (result != null) {
      messenger.showSnackBar(SnackBar(content: Text(result)));
    }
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

class _Picture extends StatefulWidget {
  const _Picture({
    super.key,
    required this.api,
    required this.file,
    required this.saver,
  });

  final Null9Api api;
  final SharedFile file;
  final FileSaver saver;

  @override
  State<_Picture> createState() => _PictureState();
}

class _PictureState extends State<_Picture> {
  static const _width = 400.0, _height = 300.0;

  /// How often the person asked for it.
  int _asked = 0;

  void _ask() => setState(() => _asked++);

  @override
  Widget build(BuildContext context) {
    final file = widget.file;
    final save = _SaveButton(widget.api, file, widget.saver);
    if (!FileSettings.loadsPictures(context) && _asked == 0) {
      return _FileRow(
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
    return Image(
      // A new key makes it load again.
      key: ValueKey(_asked),
      image: picture,
      excludeFromSemantics: true,
      errorBuilder: (context, error, _) => error is ApiException
          ? _FileRow(
              file,
              save: save,
              note: error.message,
              action: TextButton(
                onPressed: _ask,
                child: const Text('Try again'),
              ),
            )
          : _FileRow(file, save: save, note: 'This picture can’t be shown.'),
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
        return Semantics(
          label: 'Picture ${file.name}. Open larger',
          button: true,
          child: Material(
            color: palette.panel,
            borderRadius: palette.corners,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => showDialog<void>(
                context: context,
                builder: (_) =>
                    _LargePicture(api: widget.api, file: file, save: save),
              ),
              child: Padding(
                // Leaves room to see that it has the focus.
                padding: const EdgeInsets.all(3),
                child: ConstrainedBox(
                  // Even a picture one pixel wide can be pressed.
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                    maxWidth: _width,
                    maxHeight: _height,
                  ),
                  child: image,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Theme extends StatefulWidget {
  const _Theme({
    super.key,
    required this.api,
    required this.file,
    required this.saver,
  });

  final Null9Api api;
  final SharedFile file;
  final FileSaver saver;

  @override
  State<_Theme> createState() => _ThemeState();
}

class _ThemeState extends State<_Theme> {
  late Look? _theme = loadedTheme(widget.api, widget.file.id);
  bool _isAsked = false;

  /// Why it does not show, and whether another try could help.
  String? _problem;
  bool _mayTryAgain = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_isAsked && _theme == null && FileSettings.loadsPictures(context)) {
      _isAsked = true;
      unawaited(_load());
    }
  }

  void _ask() {
    setState(() {
      _isAsked = true;
      _problem = null;
    });
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final theme = await loadTheme(widget.api, widget.file.id);
      if (mounted) setState(() => _theme = theme);
    } on ApiException catch (error) {
      _fail(error.message, mayTryAgain: true);
    } on ThemeFileException catch (error) {
      _fail(error.message);
    }
  }

  void _fail(String problem, {bool mayTryAgain = false}) {
    if (!mounted) return;
    setState(() {
      _problem = problem;
      _mayTryAgain = mayTryAgain;
    });
  }

  @override
  Widget build(BuildContext context) {
    final save = _SaveButton(widget.api, widget.file, widget.saver);
    if (_theme case final theme?) {
      return ThemeCard(theme: theme, note: 'Theme', actions: [save]);
    }
    return _FileRow(
      widget.file,
      save: save,
      note: _problem ?? (_isAsked ? 'Loading' : null),
      action: !_isAsked || _mayTryAgain && _problem != null
          ? TextButton(
              onPressed: _ask,
              child: Text(_isAsked ? 'Try again' : 'Show'),
            )
          : null,
    );
  }
}

/// A picture across the whole window. Two fingers or the mouse wheel zoom in.
class _LargePicture extends StatelessWidget {
  const _LargePicture({
    required this.api,
    required this.file,
    required this.save,
  });

  final Null9Api api;
  final SharedFile file;
  final Widget save;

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
          child: InteractiveViewer(
            maxScale: 8,
            child: Center(
              child: Image(
                image: SharedPicture(api, file.id, maxSide: 4096),
                semanticLabel: 'Picture ${file.name}',
                errorBuilder: (_, _, _) =>
                    const Text('This picture can’t be shown.'),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
