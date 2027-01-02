import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import '../times/moment.dart' show monthNames;

/// "December 2026" for "2026-12". A newer server may say something else, which stays as it is.
String monthInWords(String month) {
  final (year, name) = _partsOf(month);
  return name == null ? month : '$name $year';
}

/// "December" for "2026-12".
String monthName(String month) => _partsOf(month).$2 ?? month;

(String, String?) _partsOf(String month) {
  final parts = month.split('-');
  final number = int.tryParse(parts.last) ?? 0;
  return parts.length == 2 && number >= 1 && number <= 12
      ? (parts.first, monthNames[number - 1])
      : (month, null);
}

/// A part of the page on a plane of its own.
class StatsCard extends StatelessWidget {
  const StatsCard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.panel,
        borderRadius: palette.corners,
      ),
      child: child,
    );
  }
}

/// The name of a [StatsCard], with what it is about at the end of the line.
class StatsHeading extends StatelessWidget {
  const StatsHeading(this.title, {super.key, required this.detail});

  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      children: [
        Semantics(
          header: true,
          child: Text(
            title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
        ),
        Text(
          detail,
          style: TextStyle(fontSize: 14, color: context.palette.muted),
        ),
      ],
    ),
  );
}
