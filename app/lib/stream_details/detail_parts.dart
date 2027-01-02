import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';

/// The parts that the details of a stream and of a call share.

const detailHeading = TextStyle(fontSize: 16, fontWeight: FontWeight.bold);

String dataInWords(int kbps) =>
    kbps < 1000 ? '$kbps kbps' : '${(kbps / 1000).toStringAsFixed(1)} Mbps';

/// The same with the most that it could be now, if that is known.
String dataOfInWords(int kbps, int? most) {
  final now = dataInWords(kbps);
  if (most == null) return now;
  final goal = dataInWords(most);
  final [number, unit] = now.split(' ');
  return '${goal.endsWith(' $unit') ? number : now} of up to $goal';
}

/// A [part] from 0 to 1.
String partInWords(double part) {
  final percent = part * 100;
  if (percent == 0) return '0%';
  return percent < 0.1
      ? 'Less than 0.1%'
      : '${percent.toStringAsFixed(percent < 10 ? 1 : 0)}%';
}

String timeInWords(Duration time) =>
    time.inMilliseconds < 1 ? 'Less than 1 ms' : '${time.inMilliseconds} ms';

class DetailWords extends StatelessWidget {
  const DetailWords(this.text, {super.key, this.colour});

  final String text;
  final Color? colour;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(
      fontSize: 14,
      height: 1.4,
      color: colour ?? context.palette.muted,
    ),
  );
}

class DetailRow extends StatelessWidget {
  const DetailRow({super.key, required this.name, required this.value});

  final String name;
  final String value;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      // The value goes below the name where both don't fit, as with large text.
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        spacing: 16,
        children: [
          Text(
            name,
            style: TextStyle(fontSize: 14, color: context.palette.muted),
          ),
          Text(
            value,
            style: const TextStyle(
              fontSize: 14,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    ),
  );
}
