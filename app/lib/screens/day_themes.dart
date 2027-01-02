import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../state/settings.dart';
import '../theme/half_of_day.dart';
import '../theme/look.dart';
import '../theme/palette.dart';
import 'parts.dart';

IconData iconOfHalf(HalfOfDay half) => half == HalfOfDay.day
    ? Icons.light_mode_outlined
    : Icons.dark_mode_outlined;

bool _isPhone(BuildContext context) =>
    Theme.of(context).platform == TargetPlatform.android;

String _clock(BuildContext context, int minutes) =>
    MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );

int _startOf(Settings settings, HalfOfDay half) =>
    half == HalfOfDay.day ? settings.dayFrom : settings.nightFrom;

/// When the theme for [half] comes, such as "at 20:00" or "when the system is dark".
String comingOf(BuildContext context, Settings settings, HalfOfDay half) =>
    settings.dayUsesTimes
    ? 'at ${_clock(context, _startOf(settings, half))}'
    : _whenSystem(context, half);

String _whenSystem(BuildContext context, HalfOfDay half) =>
    'when the ${_isPhone(context) ? 'phone' : 'system'} is '
    '${half == HalfOfDay.day ? 'light' : 'dark'}';

/// One theme for the day and one for the night: the switch, the two, and when they change.
class DayThemes extends StatefulWidget {
  const DayThemes({
    super.key,
    required this.settings,
    required this.edited,
    required this.onEdit,
  });

  final Settings settings;

  /// The half whose theme the rest of the page changes.
  final HalfOfDay edited;
  final ValueChanged<HalfOfDay> onEdit;

  @override
  State<DayThemes> createState() => _DayThemesState();
}

class _DayThemesState extends State<DayThemes> {
  Settings get _settings => widget.settings;

  /// The time that the person chose for both, which can't be used.
  int? _sameTime;

  Future<void> _pickTime(HalfOfDay half) async {
    final before = _sameTime ?? _startOf(_settings, half);
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: before ~/ 60, minute: before % 60),
      helpText: half == HalfOfDay.day ? 'Day from' : 'Night from',
    );
    if (time == null || !mounted) return;
    final picked = time.hour * 60 + time.minute;
    final other = _sameTime ?? _startOf(_settings, half.other);
    final isUsed = half == HalfOfDay.day
        ? _settings.setDayTimes(day: picked, night: other)
        : _settings.setDayTimes(day: other, night: picked);
    setState(() => _sameTime = isUsed ? null : picked);
  }

  String _when(HalfOfDay half) {
    if (half == _settings.half) return 'Now';
    final text = _settings.dayUsesTimes
        ? 'from ${_clock(context, _startOf(_settings, half))}'
        : _whenSystem(context, half);
    return '${text[0].toUpperCase()}${text.substring(1)}';
  }

  Widget _place(HalfOfDay half) => _Place(
    half: half,
    theme: _settings.lookFor(half),
    when: _when(half),
    isPicked: half == widget.edited,
    onTap: () => widget.onEdit(half),
  );

  Widget _places() => LayoutBuilder(
    builder: (context, box) {
      final [day, night] = [for (final half in HalfOfDay.values) _place(half)];
      // Two beside each other need room for the names, which grow with the text.
      final least = MediaQuery.textScalerOf(context).scale(400);
      return box.maxWidth < least
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [day, night],
            )
          : Align(
              alignment: AlignmentDirectional.centerStart,
              child: ConstrainedBox(
                // Ends where three cards of the list of themes end.
                constraints: BoxConstraints(maxWidth: max(410, least)),
                child: IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 10,
                    children: [
                      Expanded(child: day),
                      Expanded(child: night),
                    ],
                  ),
                ),
              ),
            );
    },
  );

  Widget _changes(TextStyle muted) {
    final device = _isPhone(context) ? 'phone' : 'computer';
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: 'Changes',
      child: RadioGroup<bool>(
        groupValue: _settings.dayFollowsSystem,
        onChanged: (follows) => _settings.dayFollowsSystem = follows!,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ExcludeSemantics(child: Text('Changes', style: muted)),
            RadioListTile(
              contentPadding: EdgeInsets.zero,
              value: true,
              title: const Text('With the system'),
              subtitle: Text(
                _settings.systemSaysLightOrDark
                    ? 'When this $device changes between light and dark'
                    : 'This system does not say it, so the times count.',
                style: muted,
              ),
            ),
            RadioListTile(
              contentPadding: EdgeInsets.zero,
              value: false,
              title: const Text('At set times'),
              subtitle: Text('In the time of this device', style: muted),
            ),
          ],
        ),
      ),
    );
  }

  Widget _time(HalfOfDay half) {
    final label = half == HalfOfDay.day ? 'Day from' : 'Night from';
    final time = _clock(context, _sameTime ?? _startOf(_settings, half));
    // Together, and below each other only if the text is very large.
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      children: [
        ExcludeSemantics(child: Text(label)),
        OutlinedButton(
          onPressed: () => _pickTime(half),
          child: Text(time, semanticsLabel: '$label $time'),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(fontSize: 14, color: context.palette.muted);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('One theme for the day, one for the night'),
          value: _settings.followsDay,
          onChanged: (isOn) => _settings.followsDay = isOn,
        ),
        if (_settings.followsDay) ...[
          const SizedBox(height: 8),
          _places(),
          const SizedBox(height: 16),
          _changes(muted),
          if (_settings.dayUsesTimes) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 16,
              runSpacing: 8,
              children: [for (final half in HalfOfDay.values) _time(half)],
            ),
            if (_sameTime != null)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Note(
                  title: 'Choose two different times.',
                  text: 'Until then, the times from before count.',
                ),
              ),
          ],
        ],
        const SizedBox(height: 16),
      ],
    );
  }
}

/// The theme of one half, and when it comes.
class _Place extends StatelessWidget {
  const _Place({
    required this.half,
    required this.theme,
    required this.when,
    required this.isPicked,
    required this.onTap,
  });

  final HalfOfDay half;
  final Look theme;
  final String when;
  final bool isPicked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final muted = TextStyle(fontSize: 14, color: palette.muted);
    final name = half == HalfOfDay.day ? 'Day' : 'Night';
    return Semantics(
      button: true,
      selected: isPicked,
      label: '$name, ${theme.name}. $when',
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: palette.panel,
        shape: RoundedRectangleBorder(
          borderRadius: palette.corners,
          side: BorderSide(
            width: 2,
            color: isPicked ? palette.warning : palette.line,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              spacing: 12,
              children: [
                _Picture(theme),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        spacing: 6,
                        children: [
                          Icon(
                            iconOfHalf(half),
                            size: 16,
                            color: palette.muted,
                          ),
                          Flexible(child: Text(name, style: muted)),
                        ],
                      ),
                      Text(
                        theme.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(when, style: muted),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The app in the colours of a theme, from far away.
class _Picture extends StatelessWidget {
  const _Picture(this.theme);

  final Look theme;

  static Widget _lines(List<(Color, double)> lines) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisAlignment: MainAxisAlignment.center,
    spacing: 5,
    children: [
      for (final (colour, width) in lines)
        Container(
          width: width,
          height: 3,
          decoration: BoxDecoration(
            color: colour,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final own = Palette.of(theme);
    return Container(
      width: 66,
      height: 42,
      foregroundDecoration: BoxDecoration(
        border: Border.all(color: context.palette.line),
        borderRadius: BorderRadius.circular(6),
      ),
      decoration: BoxDecoration(
        color: own.main,
        borderRadius: BorderRadius.circular(6),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          Container(
            width: 20,
            color: own.list,
            padding: const EdgeInsets.only(left: 4),
            child: _lines([
              (own.listMuted, 10),
              (theme.accent, 12),
              (own.listMuted, 9),
            ]),
          ),
          _lines([(own.text, 20), (own.muted, 30), (own.muted, 24)]),
        ],
      ),
    );
  }
}
