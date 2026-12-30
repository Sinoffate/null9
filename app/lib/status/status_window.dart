import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../profiles/person_picture.dart';
import '../reactions/reaction_dialogs.dart';
import '../permissions/parts.dart';
import '../permissions/ranks.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'own_menu.dart' show statusProblem;
import 'person_status.dart';
import 'status_look.dart';

/// Lets the person write a few words that others see below their name.
Future<void> showStatusWindow(
  BuildContext context,
  Session session, {
  bool isPhone = false,
}) => isPhone
    ? showModalBottomSheet<void>(
        context: context,
        backgroundColor: context.palette.panel,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => StatusWindow(session: session, isPhone: true),
      )
    : showDialog<void>(
        context: context,
        builder: (_) => StatusWindow(session: session),
      );

/// When the words go away by themselves.
enum _End {
  never('Never'),
  halfHour('After 30 minutes', Duration(minutes: 30)),
  hour('After 1 hour', Duration(hours: 1)),
  fourHours('After 4 hours', Duration(hours: 4)),
  day('At the end of the day'),
  picked('At a time you chose'),
  pick('Choose a time…');

  const _End(this.title, [this.after]);

  final String title;
  final Duration? after;
}

class StatusWindow extends StatefulWidget {
  const StatusWindow({super.key, required this.session, this.isPhone = false});

  final Session session;
  final bool isPhone;

  @override
  State<StatusWindow> createState() => _StatusWindowState();
}

class _StatusWindowState extends State<StatusWindow> {
  late final PersonStatus _before = widget.session.account.status;
  late final _words = TextEditingController(text: _before.words);
  late String _emoji = _before.emoji;
  late DateTime? _picked = _before.endsAt;

  /// Old words mislead, so new ones go away unless the person says otherwise.
  late _End _end = _before.line.isEmpty
      ? _End.hour
      : _picked == null
      ? _End.never
      : _End.picked;

  /// So that the times on screen stay right while the window is open.
  late final Timer _clock;
  String? _problem;
  bool _isSaving = false;
  int _round = 0;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(
      const Duration(seconds: 30),
      (_) => setState(() {}),
    );
  }

  @override
  void dispose() {
    _clock.cancel();
    _words.dispose();
    super.dispose();
  }

  DateTime? _timeOf(_End end, DateTime now) => switch (end) {
    _End.never || _End.pick => null,
    _End.picked => _picked,
    _End.day => DateTime(now.year, now.month, now.day + 1),
    _ => now.add(end.after!),
  };

  String _titleOf(_End end, DateTime now) {
    final time = _timeOf(end, now);
    if (time == null) return end.title;
    final text = dayAndTime(context, time, now: now);
    final isToday = DateUtils.isSameDay(time, now);
    if (end == _End.picked) {
      return isToday
          ? 'At $text'
          : '${text[0].toUpperCase()}${text.substring(1)}';
    }
    // The end of the day is midnight, which no longer belongs to it.
    return end == _End.day
        ? '${end.title}, at ${dayAndTime(context, time, now: time)}'
        : '${end.title}, ${isToday ? 'at ' : ''}$text';
  }

  Future<void> _choose(_End end) async {
    if (end != _End.pick) {
      return setState(() {
        _end = end;
        _problem = null;
      });
    }
    setState(() => _round++);
    final now = DateTime.now();
    final start = _timeOf(_end, now) ?? now.add(const Duration(hours: 1));
    final day = await showDatePicker(
      context: context,
      initialDate: start.isBefore(now) ? now : start,
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
      helpText: 'Remove it on',
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(start),
      helpText: 'Remove it at',
    );
    if (time == null || !mounted) return;
    setState(() {
      _picked = DateTime(day.year, day.month, day.day, time.hour, time.minute);
      _end = _End.picked;
      _problem = null;
    });
  }

  Future<void> _chooseEmoji() async {
    final chosen = await chooseEmoji(context, title: 'Choose an emoji');
    if (chosen != null && mounted) setState(() => _emoji = chosen.emoji);
  }

  Future<void> _save(PersonStatus status) async {
    setState(() {
      _isSaving = true;
      _problem = null;
    });
    try {
      await widget.session.setStatus(status);
      if (mounted) Navigator.pop(context);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _problem = statusProblem(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.session, _words]),
    builder: (context, _) {
      final palette = context.palette;
      final session = widget.session;
      final now = DateTime.now();
      final availability = session.account.status.availability;
      final left =
          PersonStatus.mostCharacters - PersonStatus.charactersIn(_words.text);
      final endsAt = _timeOf(_end, now);
      final isOver = endsAt != null && !endsAt.isAfter(now);
      final status = PersonStatus(
        availability: availability,
        emoji: _emoji,
        words: _words.text.trim(),
        endsAt: endsAt,
      );
      final maySave =
          !_isSaving && left >= 0 && !isOver && status.line.isNotEmpty;
      final hint = TextStyle(fontSize: 14, color: palette.muted);
      final wrong = TextStyle(fontSize: 14, color: palette.danger);

      final content = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            spacing: 10,
            children: [
              Semantics(
                button: true,
                label: _emoji.isEmpty
                    ? 'Choose an emoji'
                    : 'Emoji $_emoji, choose another',
                excludeSemantics: true,
                onTap: _chooseEmoji,
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    padding: EdgeInsets.zero,
                    minimumSize: Size(56, widget.isPhone ? 56 : 48),
                  ),
                  onPressed: _chooseEmoji,
                  child: _emoji.isEmpty
                      ? const Icon(Icons.sentiment_satisfied_outlined)
                      : Text(_emoji, style: const TextStyle(fontSize: 22)),
                ),
              ),
              Expanded(
                child: LabelledField(
                  label:
                      'Your words, up to ${PersonStatus.mostCharacters} '
                      'characters',
                  controller: _words,
                  autofocus: true,
                  onSubmitted: maySave ? () => _save(status) : null,
                  button: _words.text.isEmpty && _emoji.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear',
                          onPressed: () {
                            setState(() => _emoji = '');
                            _words.clear();
                          },
                          icon: const Icon(Icons.close),
                        ),
                ),
              ),
            ],
          ),
          if (left < 20)
            Semantics(
              liveRegion: true,
              child: Text(
                left < 0 ? '${-left} too many' : '$left left',
                textAlign: TextAlign.end,
                style: left < 0 ? wrong : hint,
              ),
            ),
          const SizedBox(height: 16),
          const Text('Remove it by itself', style: TextStyle(fontSize: 15)),
          const SizedBox(height: 6),
          DropdownButtonFormField<_End>(
            // Forgets a choice that the person did not go through with.
            key: ValueKey((_end, _round)),
            initialValue: _end,
            isExpanded: true,
            items: [
              for (final end in _End.values)
                if (end != _End.picked || _picked != null)
                  DropdownMenuItem(
                    value: end,
                    child: Text(
                      _titleOf(end, now),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
            ],
            onChanged: (end) => unawaited(_choose(end!)),
          ),
          if (isOver)
            Text('Choose a time that is still to come.', style: wrong),
          const SizedBox(height: 16),
          const Text('Others see', style: TextStyle(fontSize: 15)),
          const SizedBox(height: 6),
          _Preview(session: session, status: status),
          const SizedBox(height: 12),
          const Muted('Everyone who shares a server with you can see this.'),
          if (_problem case final problem?) ...[
            const SizedBox(height: 12),
            Note(text: problem, isError: true),
          ],
        ],
      );
      final save = FilledButton(
        onPressed: maySave ? () => _save(status) : null,
        child: const Text('Save'),
      );
      final cancel = OutlinedButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      );
      final remove = _before.line.isEmpty
          ? null
          : TextButton(
              onPressed: _isSaving
                  ? null
                  : () => _save(PersonStatus(availability: availability)),
              child: const Text('Remove it'),
            );
      if (!widget.isPhone) {
        return AlertDialog(
          scrollable: true,
          title: const Text('Your status'),
          content: SizedBox(width: 450, child: content),
          actions: [?remove, cancel, save],
        );
      }
      return Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            16,
            20,
            16,
            16 + MediaQuery.paddingOf(context).bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: const Text(
                  'Your status',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                ),
              ),
              const SizedBox(height: 16),
              content,
              const SizedBox(height: 16),
              Row(
                spacing: 10,
                children: [
                  Expanded(child: cancel),
                  Expanded(child: save),
                ],
              ),
              ?remove,
            ],
          ),
        ),
      );
    },
  );
}

/// The person as they stand in the list of people.
class _Preview extends StatelessWidget {
  const _Preview({required this.session, required this.status});

  final Session session;
  final PersonStatus status;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final account = session.account;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: palette.list,
        borderRadius: palette.corners,
      ),
      child: MergeSemantics(
        child: Row(
          spacing: 11,
          children: [
            WithStatusSign(
              availability: status.availability,
              size: 24,
              back: palette.list,
              child: PersonPicture(
                id: account.id,
                name: account.displayName,
                size: 24,
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    account.displayName,
                    semanticsLabel: nameWithSign(
                      account.displayName,
                      status.availability,
                    ),
                    style: TextStyle(
                      fontSize: 16,
                      color:
                          palette.roleOnList(
                            session.colourRoleOf(account.id)?.color,
                          ) ??
                          palette.listText,
                    ),
                  ),
                  if (status.line.isNotEmpty)
                    StatusLine(
                      status.line,
                      style: TextStyle(fontSize: 13, color: palette.listMuted),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
