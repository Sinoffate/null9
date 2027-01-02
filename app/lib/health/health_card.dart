import 'package:material_ui/material_ui.dart';

import '../permissions/parts.dart';
import '../theme/palette.dart';
import 'health_chart.dart';
import 'health_text.dart';
import 'machine_health.dart';

/// Says in a word how something does. Null stands for something that is off.
class HealthSign extends StatelessWidget {
  const HealthSign(this.state, {super.key});

  final HealthState? state;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        Icon(
          switch (state) {
            HealthState.fine => Icons.check_circle_outline,
            HealthState.watch || null => Icons.info_outline,
            HealthState.act => Icons.warning_amber_rounded,
          },
          size: 18,
          color: switch (state) {
            HealthState.watch => palette.warning,
            HealthState.act => palette.danger,
            _ => palette.muted,
          },
        ),
        Text(switch (state) {
          HealthState.fine => 'Fine',
          HealthState.watch => 'Watch',
          HealthState.act => 'Act now',
          null => 'Off',
        }, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
      ],
    );
  }
}

/// One number about the machine.
class HealthCard extends StatelessWidget {
  const HealthCard({
    super.key,
    required this.title,
    required this.value,
    required this.detail,
    this.part,
    this.state,
  });

  const HealthCard.unknown(this.title, {super.key})
    : value = 'Not known',
      detail = 'This machine does not say',
      part = null,
      state = null;

  /// How full a disk or the memory is. [more] goes after its size.
  factory HealthCard.space(
    String title,
    Space? space, {
    required String Function(int bytes) write,
    String more = '',
  }) => space == null
      ? HealthCard.unknown(title)
      : HealthCard(
          title: title,
          value: '${write(space.free)} free',
          detail: [
            'Of ${write(space.total)}$more',
            if (space.state != HealthState.fine) '${leftText(space)} left',
          ].join('. '),
          part: space.part,
          state: space.state,
        );

  final String title;
  final String value;
  final String detail;

  /// How much is used, from 0 to 1. Null without a limit.
  final double? part;

  /// Null where nothing counts as too much.
  final HealthState? state;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final colour = switch (state) {
      HealthState.watch => palette.warning,
      HealthState.act => palette.danger,
      _ => measureColour(palette, palette.panel),
    };
    return MergeSemantics(
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: palette.panel,
          borderRadius: palette.corners,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            Row(
              spacing: 6,
              children: [
                Expanded(
                  child: Text(title, style: const TextStyle(fontSize: 15)),
                ),
                if (state case final state?) HealthSign(state),
              ],
            ),
            Text(value, style: palette.heading(24)),
            if (part case final part?)
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: SizedBox(
                  height: 8,
                  child: ColoredBox(
                    color: palette.line,
                    child: FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: part.clamp(0, 1),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: colour,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                  ),
                ),
              )
            else
              const SizedBox(height: 8),
            Muted(detail),
          ],
        ),
      ),
    );
  }
}
