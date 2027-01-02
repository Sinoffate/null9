import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../permissions/parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import 'models.dart';

/// Writes the message of the day of the server on screen.
class WelcomeSettings extends StatefulWidget {
  const WelcomeSettings({super.key, required this.session});

  final Session session;

  @override
  State<WelcomeSettings> createState() => _WelcomeSettingsState();
}

class _WelcomeSettingsState extends State<WelcomeSettings> {
  final _heading = TextEditingController();
  final _text = TextEditingController();
  bool _isOn = false;

  /// The last day that the message is shown. Null for no end.
  DateTime? _lastDay;

  /// What the server had when the fields were filled in.
  DailyMessage? _saved;
  bool _isBusy = false;
  String? _problem;

  DailyMessage? get _current =>
      widget.session.welcomes.messageOf(widget.session.serverId);

  /// It ends at midnight, which no longer belongs to that day.
  static DateTime? _lastDayOf(DailyMessage? message) =>
      switch (message?.endsAt) {
        final end? => DateUtils.dateOnly(
          end.subtract(const Duration(microseconds: 1)),
        ),
        null => null,
      };

  bool get _isChanged =>
      _isOn != (_saved != null) ||
      _isOn &&
          (_heading.text.trim() != _saved?.heading ||
              _text.text.trim() != _saved?.text ||
              _lastDay != _lastDayOf(_saved));

  @override
  void initState() {
    super.initState();
    _fill();
  }

  @override
  void didUpdateWidget(WelcomeSettings old) {
    super.didUpdateWidget(old);
    final now = _current;
    final isSame = now?.id == _saved?.id && now?.endsAt == _saved?.endsAt;
    // Someone else may have changed it. What this person typed stays.
    if (!isSame && !_isBusy && !_isChanged) _fill();
  }

  @override
  void dispose() {
    _heading.dispose();
    _text.dispose();
    super.dispose();
  }

  void _fill() {
    final now = _saved = _current;
    _isOn = now != null;
    _heading.text = now?.heading ?? '';
    _text.text = now?.text ?? '';
    _lastDay = _lastDayOf(now);
  }

  Future<void> _pickDay() async {
    final today = DateUtils.dateOnly(DateTime.now());
    final day = await showDatePicker(
      context: context,
      initialDate: switch (_lastDay) {
        final day? when !day.isBefore(today) => day,
        _ => today,
      },
      firstDate: today,
      lastDate: DateTime(today.year + 1, today.month, today.day),
      helpText: 'Its last day',
    );
    if (day != null && mounted) setState(() => _lastDay = day);
  }

  Future<void> _save() async {
    final welcomes = widget.session.welcomes;
    final serverId = widget.session.serverId!;
    final heading = _heading.text.trim();
    if (_isOn && heading.isEmpty) {
      return setState(() => _problem = 'Type a heading first.');
    }
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      if (_isOn) {
        await welcomes.write(
          serverId,
          heading: heading,
          text: _text.text.trim(),
          endsAt: switch (_lastDay) {
            final day? => DateTime(day.year, day.month, day.day + 1),
            null => null,
          },
        );
      } else {
        await welcomes.takeDown(serverId);
      }
      if (!mounted) return;
      _fill();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _isOn
                ? 'Saved. Everyone sees a new message once.'
                : 'The message of the day is gone.',
          ),
        ),
      );
    } on ApiException catch (error) {
      _problem = error.message;
    }
    if (mounted) setState(() => _isBusy = false);
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.session.server?.name ?? 'the server';
    final day = _lastDay;
    return Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 16,
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Message of the day',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              subtitle: Text('Everyone sees it once, when they open $name'),
              value: _isOn,
              onChanged: _isBusy
                  ? null
                  : (isOn) => setState(() => _isOn = isOn),
            ),
            if (_isOn) ...[
              LabelledField(
                label: 'Heading',
                controller: _heading,
                isEnabled: !_isBusy,
                onChanged: (_) => setState(() {}),
              ),
              LabelledField(
                label: 'Text',
                controller: _text,
                lines: 4,
                isEnabled: !_isBusy,
                onChanged: (_) => setState(() {}),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 6,
                children: [
                  const Text('Last day', style: TextStyle(fontSize: 15)),
                  Wrap(
                    spacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _isBusy ? null : () => unawaited(_pickDay()),
                        icon: const Icon(Icons.calendar_today_outlined),
                        label: Text(
                          day == null
                              ? 'No last day'
                              : MaterialLocalizations.of(context)
                                    .formatFullDate(day),
                        ),
                      ),
                      if (day != null)
                        IconButton(
                          tooltip: 'No last day',
                          onPressed: _isBusy
                              ? null
                              : () => setState(() => _lastDay = null),
                          icon: const Icon(Icons.close),
                        ),
                    ],
                  ),
                ],
              ),
              const Muted(
                'With another heading or text, everyone sees it again. In a call '
                'it waits until the call is over.',
              ),
            ] else if (_saved != null)
              const Muted(
                'Once you save this, the message is gone for everyone.',
              ),
            if (_problem case final problem?) Problem(problem),
            FilledButton(
              onPressed: _isBusy || !_isChanged
                  ? null
                  : () => unawaited(_save()),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }
}
