import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../permissions/parts.dart';
import '../theme/palette.dart';
import 'health_chart.dart';
import 'health_text.dart';
import 'machine_health.dart';

/// The last 7 days, as charts or as a table.
class HealthWeek extends StatefulWidget {
  const HealthWeek({
    super.key,
    required this.health,
    required this.rows,
    this.hasTitle = true,
  });

  final MachineHealth health;
  final List<HealthRow> rows;

  /// False where the page has this title already.
  final bool hasTitle;

  @override
  State<HealthWeek> createState() => _HealthWeekState();
}

class _HealthWeekState extends State<HealthWeek> {
  bool _isTable = false;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 12,
    children: [
      Row(
        children: [
          Expanded(
            child: widget.hasTitle
                ? const SectionTitle('The last 7 days')
                : const SizedBox(),
          ),
          if (widget.rows.isNotEmpty)
            TextButton(
              onPressed: () => setState(() => _isTable = !_isTable),
              child: Text(_isTable ? 'Show as charts' : 'Show as a table'),
            ),
        ],
      ),
      if (widget.rows.isEmpty)
        const Muted(
          'The first of these numbers comes about 10 minutes after the server '
          'starts.',
          size: 15,
        )
      else if (_isTable)
        _table(context)
      else
        _charts(),
    ],
  );

  Widget _charts() {
    final MachineHealth(:files, :isSameDisk) = widget.health;
    final until = DateTime.now();
    final from = until.subtract(HealthChart.span);
    final rows = [
      for (final row in widget.rows)
        if (row.at.isAfter(from)) row,
    ];
    HealthChart? chart(
      String title,
      String unit,
      double Function(int number) show,
      int? Function(HealthRow row) read, {
      double? warnsAt,
    }) {
      final points = [
        for (final row in rows)
          if (read(row) case final number?) (at: row.at, value: show(number)),
      ];
      return points.isEmpty
          ? null
          : HealthChart(
              title: title,
              unit: unit,
              points: points,
              until: until,
              warnsAt: warnsAt,
            );
    }

    // A large disk is easier to read in TB.
    final isLarge = (files?.free ?? 0) >= 1e12;
    final size = isLarge ? 1e12 : 1e9;
    final charts = [
      ?chart(
        isSameDisk ? 'Free for files and database' : 'Free for files',
        isLarge ? 'TB' : 'GB',
        (bytes) => bytes / size,
        (row) => row.filesFree,
        warnsAt: files == null ? null : files.total * 0.15 / size,
      ),
      ?chart(
        'Free memory',
        'GB',
        (bytes) => bytes / (1 << 30),
        (row) => row.memoryFree,
      ),
      ?chart('Upload', 'Mbit/s', (rate) => rate * 8 / 1e6, (row) => row.sent),
      ?chart(
        'People in calls',
        'at once',
        (count) => count.toDouble(),
        (row) => row.people,
      ),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth < 560
            ? box.maxWidth
            : (box.maxWidth - 24) / 2;
        return Wrap(
          spacing: 24,
          runSpacing: 20,
          children: [
            for (final chart in charts) SizedBox(width: width, child: chart),
          ],
        );
      },
    );
  }

  /// A row for each day, newest first.
  Widget _table(BuildContext context) {
    final days = <DateTime, List<HealthRow>>{};
    for (final row in widget.rows.reversed) {
      final day = DateUtils.dateOnly(row.at.toLocal());
      (days[day] ??= []).add(row);
    }
    String pick(
      List<HealthRow> rows,
      int? Function(HealthRow row) read,
      int Function(int a, int b) choose,
      String Function(int number) write,
    ) {
      final numbers = rows.map(read).nonNulls;
      return numbers.isEmpty ? '' : write(numbers.reduce(choose));
    }

    final isSameDisk = widget.health.isSameDisk;
    final columns = <(String, String Function(List<HealthRow> rows))>[
      (
        isSameDisk ? 'Free for files and database' : 'Free for files',
        (rows) => pick(rows, (row) => row.filesFree, min, diskText),
      ),
      if (!isSameDisk)
        (
          'Free for database',
          (rows) => pick(rows, (row) => row.databaseFree, min, diskText),
        ),
      (
        'Free memory',
        (rows) => pick(rows, (row) => row.memoryFree, min, memoryText),
      ),
      ('Upload', (rows) => pick(rows, (row) => row.sent, max, rateText)),
      (
        'People in calls',
        (rows) => pick(rows, (row) => row.people, max, (count) => '$count'),
      ),
    ];
    Widget cell(String text, {bool isHeading = false}) => Padding(
      padding: const EdgeInsets.fromLTRB(0, 8, 20, 8),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 15,
          fontWeight: isHeading ? FontWeight.bold : null,
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        const Muted(
          'The least that was free on each day, and the most that was sent and '
          'in calls at once.',
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Table(
            defaultColumnWidth: const IntrinsicColumnWidth(),
            border: TableBorder(
              horizontalInside: BorderSide(color: context.palette.line),
            ),
            children: [
              TableRow(
                children: [
                  cell('Day', isHeading: true),
                  for (final (title, _) in columns)
                    cell(title, isHeading: true),
                ],
              ),
              for (final MapEntry(key: day, value: rows) in days.entries)
                TableRow(
                  children: [
                    cell(
                      '${dayName(day)}, '
                      '${MaterialLocalizations.of(context).formatShortMonthDay(day)}',
                    ),
                    for (final (_, write) in columns) cell(write(rows)),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }
}
