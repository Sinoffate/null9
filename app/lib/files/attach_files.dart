import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../message_body/markup.dart';
import '../message_body/table_text.dart';
import '../screens/menu_parts.dart';
import '../screens/parts.dart' show hasLargeText;
import '../theme/palette.dart';
import 'file_list.dart';
import 'file_picker.dart';
import 'file_saver.dart';
import 'file_settings.dart';
import 'long_paste.dart';
import 'outgoing_file.dart';
import 'pasted_table.dart';

/// As many as the server takes with one message.
const filesPerMessage = 10;

/// Adds files to a message that someone is writing, or makes something else instead.
class AttachButton extends StatefulWidget {
  const AttachButton({
    super.key,
    required this.files,
    required this.maxFileBytes,
    this.onMakePoll,
    this.onFindTime,
    this.onAddTask,
    this.picker = const SystemFilePicker(),
  });

  final ValueNotifier<List<OutgoingFile>> files;

  /// The largest file that the server takes. Null when no files can be shared here.
  final int? maxFileBytes;

  /// Null when no polls can be made here.
  final VoidCallback? onMakePoll;

  /// Asks when people are free. Null when nobody can do that here.
  final VoidCallback? onFindTime;

  /// Null when no tasks can be made here.
  final VoidCallback? onAddTask;
  final FilePicker picker;

  @override
  State<AttachButton> createState() => _AttachButtonState();
}

class _AttachButtonState extends State<AttachButton> {
  bool _isBusy = false;

  Future<void> _pick(int maxFileBytes) async {
    final messenger = ScaffoldMessenger.of(context);
    final files = widget.files;
    setState(() => _isBusy = true);
    final problems = await pickFiles(
      context,
      widget.picker,
      maxFileBytes: maxFileBytes,
      noRoom: () => withTables('', files.value).files.length < filesPerMessage
          ? null
          : 'A message can hold $filesPerMessage files.',
      add: (file) => files.value = [...files.value, file],
    );
    if (mounted) setState(() => _isBusy = false);
    if (problems.isNotEmpty) {
      messenger.showSnackBar(SnackBar(content: Text(problems.join('\n'))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final colour = context.palette.text;
    final addFiles = switch (widget.maxFileBytes) {
      final max? => () => unawaited(_pick(max)),
      null => null,
    };
    final groups = [
      [
        if (addFiles != null)
          MenuAction(Icons.attach_file, 'Add files', addFiles),
      ],
      [
        if (widget.onMakePoll case final make?)
          MenuAction(Icons.notes, 'Make a poll', make),
        if (widget.onFindTime case final find?)
          MenuAction(Icons.event_available_outlined, 'Find a time', find),
      ],
      [
        if (widget.onAddTask case final add?)
          MenuAction(Icons.check_box_outlined, 'Add a task', add),
      ],
    ];
    final actions = [for (final group in groups) ...group];
    if (actions.isEmpty) return const SizedBox();
    if (actions case [final only]) {
      return IconButton(
        tooltip: only.text,
        color: colour,
        icon: Icon(only.icon),
        onPressed: _isBusy ? null : only.onPressed,
      );
    }
    return MenuAnchor(
      menuChildren: menuGroups([
        for (final group in groups)
          [for (final action in group) MenuRow.of(action)],
      ]),
      builder: (context, menu, _) => IconButton(
        tooltip: widget.onAddTask != null || widget.onFindTime != null
            ? 'Add something'
            : 'Add files or a poll',
        color: colour,
        icon: const Icon(Icons.add),
        onPressed: _isBusy
            ? null
            : () => menu.isOpen ? menu.close() : menu.open(),
      ),
    );
  }
}

/// Has the person pick files and gives each to [add], until [noRoom] says why no more fit.
/// Answers why some could not be added.
Future<List<String>> pickFiles(
  BuildContext context,
  FilePicker picker, {
  required int maxFileBytes,
  required String? Function() noRoom,
  required void Function(OutgoingFile file) add,
}) async {
  final problems = <String>[];
  try {
    for (final file in await picker.pick()) {
      if (noRoom() case final full?) {
        problems.add(full);
        break;
      }
      if (file.size == 0) {
        problems.add('${file.name} is empty.');
      } else if (file.size > maxFileBytes) {
        problems.add(
          '${file.name} is too large. This server takes files of up to '
          '${sizeText(maxFileBytes)}.',
        );
      } else {
        try {
          if (!context.mounted) break;
          final ready = await prepareFile(
            file,
            cleansPhotos: FileSettings.cleansPhotos(context),
            askAnyway: (name) => _askAnyway(context, name),
          );
          if (ready != null) add(ready);
        } on FileSystemException {
          problems.add('${file.name} could not be read.');
        }
      }
    }
  } on FileSystemException {
    problems.add('The files could not be read.');
  }
  return problems;
}

Future<bool> _askAnyway(BuildContext context, String name) async {
  if (!context.mounted) return false;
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

/// The files that go with the message someone is writing.
class AttachedFiles extends StatelessWidget {
  const AttachedFiles({super.key, required this.files, this.asText, this.cut});

  final ValueNotifier<List<OutgoingFile>> files;

  /// See [PasteChoices.asText].
  final VoidCallback? Function(OutgoingFile file)? asText;

  /// See [PasteChoices.cut].
  final OutgoingFile? Function(OutgoingFile file)? cut;

  void _replace(OutgoingFile file, OutgoingFile? by) => files.value = [
    for (final other in files.value)
      if (other != file) other else ?by,
  ];

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: files,
    builder: (context, all, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        for (final file in all)
          if (file.table case final table? when table.inMessage != null)
            TableBox(
              key: ObjectKey(file),
              table: table,
              onRemove: () => _replace(file, null),
              asText: asText?.call(file),
            )
          else if (file.table != null)
            LargeTableBox(
              key: ObjectKey(file),
              file: file,
              onRemove: () => _replace(file, null),
              onCut: switch (cut?.call(file)) {
                final less? => () => _replace(file, less),
                null => null,
              },
              asText: asText?.call(file),
            )
          else if (file.pastedText case final text?)
            _PasteBox(
              // The same object for as long as only the name changes.
              key: ObjectKey(text),
              file: file,
              onName: (name) => _replace(file, pastedFile(text, name: name)),
              onRemove: () => _replace(file, null),
              asText: asText?.call(file),
            ),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final file in all.where((file) => file.pastedText == null))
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
                onDeleted: () => _replace(file, null),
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

/// A long paste that goes as a file. Its name can be typed over.
class _PasteBox extends StatefulWidget {
  const _PasteBox({
    super.key,
    required this.file,
    required this.onName,
    required this.onRemove,
    required this.asText,
  });

  final OutgoingFile file;

  /// Null for the name that Null9 suggests.
  final ValueChanged<String?> onName;
  final VoidCallback onRemove;

  /// Null if it doesn't fit into the message.
  final VoidCallback? asText;

  @override
  State<_PasteBox> createState() => _PasteBoxState();
}

class _PasteBoxState extends State<_PasteBox> {
  /// As long as the server takes.
  static const _longest = 200;

  late final _name = TextEditingController(text: widget.file.name);
  late final _focus = FocusNode()..addListener(_onFocus);
  late final _about = aboutPaste(
    widget.file.pastedText!,
    size: widget.asText == null ? widget.file.size : null,
  );

  /// Typing takes the place of the name, and leaves its ending.
  void _onFocus() {
    if (!_focus.hasFocus) return;
    // A press puts the cursor somewhere after this.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_focus.hasFocus) return;
      final name = _name.text;
      final dot = name.lastIndexOf('.');
      _name.selection = TextSelection(
        baseOffset: 0,
        extentOffset: dot > 0 ? dot : name.length,
      );
    });
  }

  void _onName(String typed) {
    final name = typed.trim();
    widget.onName(name.isEmpty ? null : safeFileName(name));
  }

  @override
  void dispose() {
    _name.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final keep = widget.asText == null
        ? null
        : OutlinedButton(
            onPressed: widget.asText,
            child: const Text('Keep it as text'),
          );
    final about = Semantics(
      liveRegion: true,
      child: Text(
        'Your paste is long, so it goes as a file. $_about',
        style: TextStyle(fontSize: 14, color: palette.muted),
      ),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: BoxDecoration(
        color: palette.panel,
        borderRadius: palette.corners,
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final isNarrow = box.maxWidth < 520 || hasLargeText(context);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 6,
            children: [
              Row(
                spacing: 8,
                children: [
                  Icon(Icons.description_outlined, color: palette.muted),
                  Expanded(
                    child: Semantics(
                      label: 'Name of the file',
                      child: TextField(
                        controller: _name,
                        focusNode: _focus,
                        onChanged: _onName,
                        inputFormatters: [
                          LengthLimitingTextInputFormatter(_longest),
                        ],
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: pasteName(widget.file.pastedText!),
                        ),
                      ),
                    ),
                  ),
                  if (!isNarrow) ?keep,
                  IconButton(
                    tooltip: 'Remove ${widget.file.name}',
                    icon: const Icon(Icons.close),
                    onPressed: widget.onRemove,
                  ),
                ],
              ),
              if (isNarrow && !hasLargeText(context))
                Row(
                  spacing: 8,
                  children: [
                    Expanded(child: about),
                    ?keep,
                  ],
                )
              else ...[
                about,
                if (isNarrow) ?keep,
              ],
            ],
          );
        },
      ),
    );
  }
}

/// What [LongPastes] gives to the field it stands around.
class PasteChoices {
  const PasteChoices._({
    required this.formatters,
    required this.asText,
    required this.cut,
    required this.note,
    required this.tableNote,
  });

  final List<TextInputFormatter> formatters;

  /// Puts what was pasted back into the message. Answers null if it doesn't fit there.
  final VoidCallback? Function(OutgoingFile file) asText;

  /// A table that is too large, with only as much as a message can show. Null if that doesn't
  /// help.
  final OutgoingFile? Function(OutgoingFile file) cut;

  /// Offers to make text a file again that was kept as text. Null if there is none.
  final Widget? Function() note;

  /// Says for below the field that its text becomes a table, or offers it. Null if neither.
  final Widget? Function() tableNote;
}

/// Has a long text that someone pastes into the field in [builder] go with the message as a
/// file, and rows from a spreadsheet as a table. It stays text if the file could not be sent.
class LongPastes extends StatefulWidget {
  const LongPastes({
    super.key,
    required this.files,
    required this.text,
    required this.maxFileBytes,
    required this.fits,
    required this.builder,
  });

  /// Null where nobody can write.
  final ValueNotifier<List<OutgoingFile>>? files;
  final TextEditingController text;

  /// Null when no files can be shared here.
  final int? maxFileBytes;

  /// Whether a message can hold this text.
  final bool Function(String text) fits;

  final Widget Function(BuildContext context, PasteChoices pastes) builder;

  @override
  State<LongPastes> createState() => _LongPastesState();
}

class _LongPastesState extends State<LongPastes> {
  late final _choices = PasteChoices._(
    formatters: [
      LongPasteFormatter(_takeTable, looksAt: mayBeTable),
      LongPasteFormatter(_take),
    ],
    asText: _asText,
    cut: (file) => cutTable(file, fits: _fitsBelow),
    note: _note,
    tableNote: _tableNote,
  );

  /// What the person kept as text.
  String? _kept;

  /// The same for a table, with all of the text that it stands in since.
  ({String pasted, int at, String all})? _keptTable;

  /// Whether [lines] fit into the message below its text and the tables that are there.
  bool _fitsBelow(String lines) => widget.fits(
    '${withTables(widget.text.text, widget.files?.value ?? const []).text}\n$lines',
  );

  bool _takeTable(String pasted) {
    final TextEditingValue(:text, :selection) = widget.text.value;
    if (selection.isValid && isInCode(text, selection.start)) return false;
    return _addTable(pasted);
  }

  bool _addTable(String pasted) {
    final LongPastes(:files, :maxFileBytes) = widget;
    if (files == null || !FileSettings.takesPastes(context)) return false;
    final rows = pastedRows(pasted);
    if (rows == null) return false;
    final file = tableToSend(pasted, rows, fits: _fitsBelow);
    if (file.table!.inMessage == null &&
        (maxFileBytes == null ||
            file.size > maxFileBytes ||
            withTables('', files.value).files.length >= filesPerMessage)) {
      return false;
    }
    files.value = [...files.value, file];
    return true;
  }

  bool _take(String pasted) {
    final LongPastes(:files, :maxFileBytes) = widget;
    if (files == null || maxFileBytes == null) return false;
    if (!FileSettings.takesPastes(context)) return false;
    if (withTables('', files.value).files.length >= filesPerMessage) {
      return false;
    }
    final file = pastedFile(pasted);
    if (file.size > maxFileBytes) return false;
    files.value = [...files.value, file];
    return true;
  }

  VoidCallback? _asText(OutgoingFile file) {
    final files = widget.files!;
    final text = widget.text;
    final TextEditingValue(text: before, :selection) = text.value;
    // Without a cursor, at the end.
    final (from, to) = selection.isValid
        ? (selection.start, selection.end)
        : (before.length, before.length);
    final pasted = file.pastedText!;
    final all = before.replaceRange(from, to, pasted);
    if (!widget.fits(all)) return null;
    return () {
      files.value = [
        for (final other in files.value)
          if (other != file) other,
      ];
      text.value = TextEditingValue(
        text: all,
        selection: TextSelection.collapsed(offset: from + pasted.length),
      );
      file.table == null
          ? _kept = pasted
          : _keptTable = (pasted: pasted, at: from, all: all);
    };
  }

  Widget? _tableNote() {
    final text = widget.text.text;
    if (_keptTable case final kept? when kept.all == text) {
      return TableNote(
        onTable: () {
          if (!_addTable(kept.pasted)) return;
          _keptTable = null;
          widget.text.value = TextEditingValue(
            text: text.replaceRange(kept.at, kept.at + kept.pasted.length, ''),
            selection: TextSelection.collapsed(offset: kept.at),
          );
        },
      );
    }
    if (!mayHoldTable(text) || !FileSettings.takesPastes(context)) return null;
    final blocks = parseMessage(text.trim(), hasTables: true);
    return tablesIn(blocks).isEmpty ? null : const TableNote();
  }

  Widget? _note() {
    final kept = _kept;
    if (kept == null || !widget.text.text.contains(kept)) return null;
    return _KeptAsText(
      lines: pasteLines(kept),
      onFile: () {
        final text = widget.text.text;
        final at = text.lastIndexOf(kept);
        if (at < 0 || !_take(kept)) return;
        _kept = null;
        widget.text.value = TextEditingValue(
          text: text.replaceRange(at, at + kept.length, ''),
          selection: TextSelection.collapsed(offset: at),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _choices);
}

class _KeptAsText extends StatelessWidget {
  const _KeptAsText({required this.lines, required this.onFile});

  final String lines;
  final VoidCallback onFile;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
    decoration: BoxDecoration(
      color: context.palette.panel,
      borderRadius: context.palette.corners,
    ),
    child: Row(
      spacing: 8,
      children: [
        Icon(Icons.chat_bubble_outline, color: context.palette.muted),
        Expanded(child: Text('This stays text, $lines')),
        TextButton(onPressed: onFile, child: const Text('Make it a file')),
      ],
    ),
  );
}
