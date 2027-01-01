import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../message_body/markup.dart';
import '../message_body/message_body.dart';
import '../message_body/table_text.dart';
import '../message_body/table_view.dart';
import '../screens/menu_parts.dart';
import '../screens/parts.dart' show hasLargeText;
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'file_settings.dart';
import 'line_link.dart' show countText;
import 'outgoing_file.dart';

const tableIcon = Icons.table_chart_outlined;

/// The lines that [rows] travel as. Null if a message can't show them as a table.
({String text, TableBlock table})? _asMessage(List<List<String>> rows) {
  if (rows.length > mostRows + 1 || rows.first.length > mostColumns) {
    return null;
  }
  final text = withBars(rows);
  return switch (parseMessage(text, hasTables: true)) {
    [final TableBlock table] => (text: text, table: table),
    _ => null,
  };
}

/// [pasted] as a table to send, which [rows] were read from. It goes in the text of the message
/// if it [fits], and as a file otherwise.
OutgoingFile tableToSend(
  String pasted,
  List<List<String>> rows, {
  required bool Function(String text) fits,
}) {
  final message = _asMessage(rows);
  final bytes = utf8.encode(asCsv(rows));
  return OutgoingFile(
    name: 'table.csv',
    size: bytes.length,
    open: () => Stream.value(bytes),
    pastedText: pasted,
    table: OutgoingTable(
      rows,
      inMessage: message != null && fits(message.text) ? message.text : null,
      shown: message == null ? rows : wordsIn(message.table, (id) => id),
    ),
  );
}

/// A message as it is sent: tables below what was [typed], and the other [files] beside it.
({String text, List<OutgoingFile> files}) withTables(
  String typed,
  List<OutgoingFile> files,
) {
  var text = typed.trim();
  final others = <OutgoingFile>[];
  for (final file in files) {
    if (file.table?.inMessage case final lines?) {
      text = text.isEmpty ? lines : '$text${_between(text)}$lines';
    } else {
      others.add(file);
    }
  }
  return (text: text, files: others);
}

/// Two tables without an empty line between them would be one.
String _between(String above) =>
    cellsOf(above.substring(above.lastIndexOf('\n') + 1)) == null
    ? '\n'
    : '\n\n';

/// Whether the place at [at] in [text] is in a block of code that was opened above it.
bool isInCode(String text, int at) =>
    _fence.allMatches(text.substring(0, at)).length.isOdd;

final _fence = RegExp(r'^ {0,3}```', multiLine: true);

/// The line of a message's menu that copies its tables. Null if it has none.
MenuRow? copyTablesRow(
  BuildContext context,
  String body,
  String Function(String id) mentionName,
) {
  if (!mayHoldTable(body) || !FileSettings.showsTables(context)) return null;
  final tables = tablesIn(
    parseMessage(StreamerScope.safeText(context, body), hasTables: true),
  );
  if (tables.isEmpty) return null;
  return MenuRow(
    icon: tableIcon,
    text: 'Copy as a table',
    onPressed: () => unawaited(
      copyAsTable(ScaffoldMessenger.of(context), [
        for (final (at, table) in tables.indexed) ...[
          if (at > 0) const [''],
          ...wordsIn(table, mentionName),
        ],
      ]),
    ),
  );
}

String _count(int count, String one) =>
    '${countText(count)} $one${count == 1 ? '' : 's'}';

/// A pasted table above the message box. It goes with the text.
class TableBox extends StatelessWidget {
  const TableBox({
    super.key,
    required this.table,
    required this.onRemove,
    required this.asText,
  });

  final OutgoingTable table;
  final VoidCallback onRemove;

  /// Null if it doesn't fit into the message.
  final VoidCallback? asText;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final rows = table.shown;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 6, 4, 12),
        decoration: BoxDecoration(
          color: palette.panel,
          border: Border.all(color: palette.line),
          borderRadius: palette.corners,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 4,
          children: [
            Row(
              spacing: 8,
              children: [
                Icon(tableIcon, size: 20, color: palette.muted),
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      'A table with ${_count(rows.first.length, 'column')} and '
                      '${_count(rows.length - 1, 'row')}',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
                if (!hasLargeText(context)) ?_keep,
                IconButton(
                  tooltip: 'Remove the table',
                  icon: const Icon(Icons.close),
                  onPressed: onRemove,
                ),
              ],
            ),
            if (hasLargeText(context)) ?_keep,
            ConstrainedBox(
              constraints: BoxConstraints(
                // The messages stay in sight, and the box below it too.
                maxHeight: MediaQuery.sizeOf(context).height * 0.3,
              ),
              child: SingleChildScrollView(
                primary: false,
                padding: const EdgeInsets.only(right: 8),
                child: TableView(
                  words: rows,
                  maySort: false,
                  cell: (row, column) => Text(rows[row][column]),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget? get _keep => switch (asText) {
    final asText? => TextButton(
      onPressed: asText,
      child: const Text('Keep it as text'),
    ),
    null => null,
  };
}

/// Says that a pasted table is too large for a message, and goes as a file.
class LargeTableBox extends StatelessWidget {
  const LargeTableBox({
    super.key,
    required this.file,
    required this.onRemove,
    required this.onCut,
    required this.asText,
  });

  final OutgoingFile file;
  final VoidCallback onRemove;

  /// Leaves out what is too much. Null if that doesn't help.
  final VoidCallback? onCut;

  /// Null if it doesn't fit into the message.
  final VoidCallback? asText;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final rows = file.table!.rows;
    final tooMany = [
      if (rows.length - 1 > mostRows) _count(rows.length - 1, 'row'),
      if (rows.first.length > mostColumns) _count(rows.first.length, 'column'),
    ].join(' and ');
    final most = [
      if (rows.length - 1 > mostRows) '$mostRows rows',
      if (rows.first.length > mostColumns) '$mostColumns columns',
    ].join(' and ');
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 6, 4, 12),
      decoration: BoxDecoration(
        color: palette.panel,
        borderRadius: palette.corners,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Icon(Icons.description_outlined, color: palette.muted),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      tooMany.isEmpty
                          ? 'This table is too long for a message'
                          : '$tooMany are too many for a message',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                  Text(
                    'It goes along as ${file.name}.',
                    style: TextStyle(fontSize: 14, color: palette.muted),
                  ),
                  if (onCut != null || asText != null)
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (onCut case final cut?)
                          OutlinedButton(
                            onPressed: cut,
                            child: Text('Cut it to $most'),
                          ),
                        if (asText case final asText?)
                          OutlinedButton(
                            onPressed: asText,
                            child: const Text('Keep it as text'),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
          IconButton(
            tooltip: 'Remove ${file.name}',
            icon: const Icon(Icons.close),
            onPressed: onRemove,
          ),
        ],
      ),
    );
  }
}

/// [file] with only as much of its table as a message can show. Null if nothing is too much, or
/// if the rest doesn't fit either.
OutgoingFile? cutTable(
  OutgoingFile file, {
  required bool Function(String text) fits,
}) {
  final rows = file.table!.rows;
  if (rows.length <= mostRows + 1 && rows.first.length <= mostColumns) {
    return null;
  }
  final cut = tableToSend(file.pastedText!, [
    for (final row in rows.take(mostRows + 1)) row.take(mostColumns).toList(),
  ], fits: fits);
  return cut.table!.inMessage == null ? null : cut;
}

/// Says below the message box what becomes of a table in it.
class TableNote extends StatelessWidget {
  const TableNote({super.key, this.onTable});

  /// Makes a table again of what was kept as text. Null if the text becomes one by itself.
  final VoidCallback? onTable;

  @override
  Widget build(BuildContext context) {
    final muted = context.palette.muted;
    return Row(
      spacing: 8,
      children: [
        Icon(tableIcon, size: 16, color: muted),
        Expanded(
          child: Text(
            onTable == null ? 'This becomes a table' : 'Pasted as text',
            style: TextStyle(fontSize: 14, color: muted),
          ),
        ),
        if (onTable case final onTable?)
          TextButton(onPressed: onTable, child: const Text('Make it a table')),
      ],
    );
  }
}
