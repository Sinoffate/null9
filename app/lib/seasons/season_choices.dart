import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../interfaces/app_interface.dart';
import '../state/settings.dart';
import '../theme/palette.dart';
import '../times/moment.dart' show monthNames;
import 'season.dart';
import 'season_art.dart';

/// Where a person chooses what falls behind their messages, and on which days of each year.
/// It suggests no days, because people's years differ.
class SeasonChooser extends StatelessWidget {
  const SeasonChooser({super.key, required this.settings, this.onTry});

  final Settings settings;

  /// Shows a season in the preview for a while. Null where no preview is in sight.
  final ValueChanged<Season>? onTry;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final quiet = TextStyle(fontSize: 15, color: palette.muted);
    final maySee = mayShowSeasons(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Text(
          'A little of it behind the messages, on the days that you choose. Each year.',
          style: quiet,
        ),
        const SizedBox(height: 4),
        for (final season in Season.values)
          _SeasonCard(
            settings: settings,
            season: season,
            onTry: maySee ? onTry : null,
          ),
        for (final overlap in settings.seasonOverlaps)
          Text(overlap, style: quiet),
        const SizedBox(height: 4),
        _about(context, maySee: maySee),
      ],
    );
  }

  Widget _about(BuildContext context, {required bool maySee}) {
    final chosen = chosenInterface(settings);
    if (!maySee) {
      final wish = MediaQuery.disableAnimationsOf(context)
          ? 'less motion'
          : 'more contrast';
      return _About(
        title: 'Off at the moment',
        text: 'Your system asks for $wish. What you chose here is kept.',
      );
    }
    if (chosen != null) {
      return _About(
        title: 'Not in ${chosen.name}',
        text: 'The seasons are drawn in the normal view only. What you chose here is kept.',
      );
    }
    final isPhone = Theme.of(context).platform == TargetPlatform.android;
    return _About(
      title: 'It rests by itself',
      text:
          '${isPhone ? 'While you share a screen, while the phone saves power, and where drawing it takes too long.' : 'While Null9 is not in front, such as behind a game, while you share a screen, and where drawing it takes too long.'} '
          'It is off if your system asks for less motion or more contrast.',
    );
  }
}

class _About extends StatelessWidget {
  const _About({required this.title, required this.text});

  final String title, text;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        Icon(Icons.info_outline, size: 20, color: palette.muted),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(text, style: TextStyle(fontSize: 15, color: palette.muted)),
            ],
          ),
        ),
      ],
    );
  }
}

class _SeasonCard extends StatelessWidget {
  const _SeasonCard({
    required this.settings,
    required this.season,
    required this.onTry,
  });

  final Settings settings;
  final Season season;
  final ValueChanged<Season>? onTry;

  static const _names = {
    Season.snow: ('Snow', Icons.ac_unit),
    Season.leaves: ('Leaves', Icons.eco_outlined),
    Season.petals: ('Petals', Icons.local_florist_outlined),
    Season.fireworks: ('Fireworks', Icons.flare),
  };

  Future<void> _pick(
    BuildContext context,
    String title,
    YearDay? day,
    void Function(Season season, YearDay day) keep,
  ) async {
    final picked = await showDialog<YearDay>(
      context: context,
      builder: (_) => YearDayDialog(title: title, day: day),
    );
    if (picked != null) keep(season, picked);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final (name, icon) = _names[season]!;
    final isOn = settings.hasSeason(season);
    final from = settings.firstDayOf(season), to = settings.lastDayOf(season);

    Widget day(
      String title,
      YearDay? day,
      void Function(Season season, YearDay day) keep,
    ) => Semantics(
      button: true,
      label: '$title: ${day?.words ?? 'not chosen'}',
      excludeSemantics: true,
      onTap: () => unawaited(_pick(context, title, day, keep)),
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          textStyle: TextStyle(fontSize: 15, fontFamily: palette.font),
        ),
        onPressed: () => unawaited(_pick(context, title, day, keep)),
        child: Text(day?.words ?? 'Day, month'),
      ),
    );

    return Material(
      color: palette.panel,
      borderRadius: palette.corners,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 10, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icon, size: 20),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    name,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                if (onTry case final onTry?)
                  TextButton(
                    onPressed: () => onTry(season),
                    child: Text(
                      'Try it',
                      semanticsLabel: 'Try ${name.toLowerCase()}',
                    ),
                  ),
                Semantics(
                  label: name,
                  child: Switch(
                    value: isOn,
                    onChanged: (isOn) => settings.setSeason(season, isOn: isOn),
                  ),
                ),
              ],
            ),
            if (isOn) ...[
              Padding(
                padding: const EdgeInsets.only(top: 2, bottom: 6),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    day(
                      'First day of ${name.toLowerCase()}',
                      from,
                      settings.setFirstDayOf,
                    ),
                    Text('to', style: TextStyle(color: palette.muted)),
                    day(
                      'Last day of ${name.toLowerCase()}',
                      to,
                      settings.setLastDayOf,
                    ),
                  ],
                ),
              ),
              if (from == null || to == null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    'Choose the first and the last day.',
                    style: TextStyle(fontSize: 15, color: palette.muted),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Asks for a day without a year.
class YearDayDialog extends StatefulWidget {
  const YearDayDialog({super.key, required this.title, this.day});

  final String title;

  /// What was chosen before.
  final YearDay? day;

  @override
  State<YearDayDialog> createState() => _YearDayDialogState();
}

class _YearDayDialogState extends State<YearDayDialog> {
  late int? _month = widget.day?.month;
  late int? _day = widget.day?.day;

  @override
  Widget build(BuildContext context) {
    final month = _month, day = _day;
    final picked = month == null || day == null ? null : YearDay.of(month, day);
    return AlertDialog(
      title: Text(widget.title),
      scrollable: true,
      content: SizedBox(
        width: 320,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            DropdownButtonFormField<int>(
              initialValue: month,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Month'),
              items: [
                for (final (number, name) in monthNames.indexed)
                  DropdownMenuItem(value: number + 1, child: Text(name)),
              ],
              onChanged: (month) => setState(() {
                _month = month;
                if (_day case final day?) {
                  _day = min(day, YearDay.daysIn(month!));
                }
              }),
            ),
            DropdownButtonFormField<int>(
              // Months have different days.
              key: ValueKey(month),
              initialValue: day,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Day'),
              items: [
                for (
                  var day = 1;
                  day <= (month == null ? 31 : YearDay.daysIn(month));
                  day++
                )
                  DropdownMenuItem(value: day, child: Text('$day')),
              ],
              onChanged: (day) => setState(() => _day = day),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: picked == null
              ? null
              : () => Navigator.pop(context, picked),
          child: const Text('Choose'),
        ),
      ],
    );
  }
}
