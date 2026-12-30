import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../screens/menu_parts.dart';
import '../theme/palette.dart';
import 'file_list.dart';
import 'file_picker.dart';
import 'file_settings.dart';
import 'outgoing_file.dart';

/// As many as the server takes with one message.
const filesPerMessage = 10;

/// Adds files to a message that someone is writing, and [others] from a menu.
class AttachButton extends StatefulWidget {
  const AttachButton({
    super.key,
    required this.files,
    required this.maxFileBytes,
    this.others = const [],
    this.picker = const SystemFilePicker(),
  });

  final ValueNotifier<List<OutgoingFile>> files;

  /// The largest file that the server takes. Null when no files can be shared here.
  final int? maxFileBytes;

  /// The rows for what else can be added.
  final List<Widget> others;
  final FilePicker picker;

  @override
  State<AttachButton> createState() => _AttachButtonState();
}

class _AttachButtonState extends State<AttachButton> {
  bool _isBusy = false;

  Future<void> _pick(int max) async {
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
        } else if (file.size > max) {
          problems.add(
            '${file.name} is too large. This server takes files of up to '
            '${sizeText(max)}.',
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
    final pick = switch (widget.maxFileBytes) {
      final max? when !_isBusy => () => unawaited(_pick(max)),
      _ => null,
    };
    if (widget.others.isEmpty) {
      return IconButton(
        tooltip: 'Add files',
        color: context.palette.text,
        icon: const Icon(Icons.attach_file),
        onPressed: pick,
      );
    }
    return MenuAnchor(
      menuChildren: menuGroups([
        [
          if (widget.maxFileBytes != null)
            MenuRow(
              icon: Icons.insert_drive_file_outlined,
              text: 'Add files',
              onPressed: pick,
            ),
        ],
        widget.others,
      ]),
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
  const AttachedFiles({super.key, required this.files});

  final ValueNotifier<List<OutgoingFile>> files;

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
            for (final file in all)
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
