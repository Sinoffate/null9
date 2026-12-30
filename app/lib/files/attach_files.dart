import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../screenshots/mark_up_page.dart';
import '../theme/palette.dart';
import 'file_list.dart';
import 'file_picker.dart';
import 'file_settings.dart';
import 'outgoing_file.dart';
import 'shared_picture.dart';

/// As many as the server takes with one message.
const filesPerMessage = 10;

/// Lets everything below it take a screenshot. [take] is null where that is not possible.
class ScreenshotTaker extends InheritedWidget {
  const ScreenshotTaker({super.key, required this.take, required super.child});

  final VoidCallback? take;

  @override
  bool updateShouldNotify(ScreenshotTaker old) => take != old.take;
}

/// Adds files to a message that someone is writing.
class AttachButton extends StatefulWidget {
  const AttachButton({
    super.key,
    required this.files,
    required this.maxFileBytes,
    this.picker = const SystemFilePicker(),
  });

  final ValueNotifier<List<OutgoingFile>> files;

  /// The largest file that the server takes.
  final int maxFileBytes;
  final FilePicker picker;

  @override
  State<AttachButton> createState() => _AttachButtonState();
}

class _AttachButtonState extends State<AttachButton> {
  bool _isBusy = false;

  Future<void> _pick() async {
    final messenger = ScaffoldMessenger.of(context);
    final files = widget.files;
    final problems = <String>[];
    setState(() => _isBusy = true);
    try {
      for (final file in await widget.picker.pick()) {
        if (files.value.length >= filesPerMessage) {
          problems.add('A message can hold $filesPerMessage files.');
          break;
        }
        if (file.size == 0) {
          problems.add('${file.name} is empty.');
        } else if (file.size > widget.maxFileBytes) {
          problems.add(
            '${file.name} is too large. This server takes files of up to '
            '${sizeText(widget.maxFileBytes)}.',
          );
        } else {
          try {
            final ready = await _prepare(file);
            if (ready != null) files.value = [...files.value, ready];
          } on FileSystemException {
            problems.add('${file.name} could not be read.');
          }
        }
      }
    } on FileSystemException {
      problems.add('The files could not be read.');
    }
    if (mounted) setState(() => _isBusy = false);
    if (problems.isNotEmpty) {
      messenger.showSnackBar(SnackBar(content: Text(problems.join('\n'))));
    }
  }

  Future<OutgoingFile?> _prepare(PickedFile file) async {
    if (!mounted) return null;
    return prepareFile(
      file,
      cleansPhotos: FileSettings.cleansPhotos(context),
      askAnyway: _askAnyway,
    );
  }

  Future<bool> _askAnyway(String name) async {
    if (!mounted) return false;
    final isSure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Send this photo as it is?'),
        content: Text(
          'Null9 can\'t take the details out of $name. It may show where and '
          'when it was taken, and with which camera.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Leave it out'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Add it anyway'),
          ),
        ],
      ),
    );
    return isSure ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final takeScreenshot = context
        .dependOnInheritedWidgetOfExactType<ScreenshotTaker>()
        ?.take;
    if (takeScreenshot == null) {
      return IconButton(
        tooltip: 'Add files',
        color: context.palette.text,
        icon: const Icon(Icons.attach_file),
        onPressed: _isBusy ? null : () => unawaited(_pick()),
      );
    }
    return MenuAnchor(
      menuChildren: [
        MenuItemButton(
          leadingIcon: const Icon(Icons.attach_file),
          onPressed: _isBusy ? null : () => unawaited(_pick()),
          child: const Text('Add files'),
        ),
        MenuItemButton(
          leadingIcon: const Icon(Icons.screenshot_monitor),
          onPressed: takeScreenshot,
          child: const Text('Take a screenshot'),
        ),
      ],
      builder: (context, menu, _) => IconButton(
        tooltip: 'Add to the message',
        color: context.palette.text,
        icon: const Icon(Icons.add),
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
      ),
    );
  }
}

/// The files that go with the message someone is writing.
class AttachedFiles extends StatelessWidget {
  const AttachedFiles({super.key, required this.files, this.maxFileBytes});

  final ValueNotifier<List<OutgoingFile>> files;

  /// The largest file that the server takes, if that is known.
  final int? maxFileBytes;

  Future<void> _markUp(BuildContext context, OutgoingFile file) async {
    final messenger = ScaffoldMessenger.of(context);
    void say(String text) =>
        messenger.showSnackBar(SnackBar(content: Text(text)));
    try {
      final marked = await markUp(context, file);
      if (marked == null) return;
      if (maxFileBytes case final most? when marked.size > most) {
        return say(
          'With what you drew, ${file.pickedName} is too large. This server takes '
          'files of up to ${sizeText(most)}.',
        );
      }
      files.value = [
        for (final other in files.value) other == file ? marked : other,
      ];
    } on NotAPicture {
      say('${file.pickedName} can\'t be marked up.');
    } on FileSystemException {
      say('${file.pickedName} could not be read.');
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: files,
    builder: (context, all, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final file in all) ...[
              InputChip(
                key: ObjectKey(file),
                label: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 240),
                  child: Text(
                    '${file.pickedName}, ${sizeText(file.size)}',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                deleteButtonTooltipMessage: 'Remove ${file.pickedName}',
                onDeleted: () => files.value = [
                  for (final other in files.value)
                    if (other != file) other,
                ],
              ),
              if ((FileSettings.of(context)?.triesLater ?? false) &&
                  canMarkUp(file))
                TextButton.icon(
                  icon: const Icon(Icons.draw_outlined),
                  label: Text(
                    'Mark up',
                    semanticsLabel: 'Mark up ${file.pickedName}',
                  ),
                  onPressed: () => unawaited(_markUp(context, file)),
                ),
            ],
          ],
        ),
        if (all.any((file) => file.isCleaned))
          Text(
            'Place, time and camera were taken out of your photos. They are sent '
            'under a plain name.',
            style: TextStyle(fontSize: 14, color: context.palette.muted),
          ),
      ],
    ),
  );
}
