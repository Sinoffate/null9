import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../permissions/parts.dart';
import '../screens/call_places.dart' show CallWindow, showCallWindow;
import '../screens/menu_parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'add_day.dart';
import 'celebration_words.dart';
import 'own_days_book.dart';

const celebrationIcon = Icons.celebration_outlined;
const _title = 'Days to celebrate';

/// The days that this person wants celebrated, as a part of their profile page. On a phone it
/// only leads to a page of its own. Nothing where no server celebrates days.
class DaysToCelebrate extends StatelessWidget {
  const DaysToCelebrate({
    super.key,
    required this.session,
    required this.isNarrow,
  });

  final Session session;
  final bool isNarrow;

  @override
  Widget build(BuildContext context) {
    if (session.celebratingServers.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: isNarrow
          ? OutlinedButton.icon(
              onPressed: () => unawaited(
                showCallWindow<void>(
                  context,
                  _WithBook(
                    session: session,
                    builder: (context, book) => CallWindow(
                      title: _title,
                      close: 'Close',
                      actions: [_AddButton(book)],
                      children: [OwnDaysList(book: book)],
                    ),
                  ),
                ),
              ),
              icon: const Icon(celebrationIcon),
              label: const Text(_title),
            )
          : _WithBook(
              session: session,
              builder: (context, book) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 16,
                    runSpacing: 8,
                    children: [
                      const PageHeading(_title, size: 18),
                      _AddButton(book),
                    ],
                  ),
                  OwnDaysList(book: book),
                ],
              ),
            ),
    );
  }
}

/// Keeps an [OwnDaysBook] for as long as it is on screen.
class _WithBook extends StatefulWidget {
  const _WithBook({required this.session, required this.builder});

  final Session session;
  final Widget Function(BuildContext context, OwnDaysBook book) builder;

  @override
  State<_WithBook> createState() => _WithBookState();
}

class _WithBookState extends State<_WithBook> {
  late final _book = OwnDaysBook(widget.session);

  @override
  void dispose() {
    _book.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _book,
    builder: (context, _) => widget.builder(context, _book),
  );
}

class _AddButton extends StatelessWidget {
  const _AddButton(this.book);

  final OwnDaysBook book;

  @override
  Widget build(BuildContext context) => FilledButton.icon(
    onPressed: book.isLoaded && book.withRoom.isNotEmpty
        ? () => unawaited(addDay(context, book))
        : null,
    icon: const Icon(Icons.add),
    label: const Text('Add a day'),
  );
}

/// The days of [book], and the switch for the years on each server.
class OwnDaysList extends StatelessWidget {
  const OwnDaysList({super.key, required this.book});

  final OwnDaysBook book;

  @override
  Widget build(BuildContext context) {
    final days = book.days;
    final problem = book.problem;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        const Muted(
          'Pick any day of the year that matters to you, and say what it is in '
          'your own words. The server you choose celebrates it in one of its '
          'channels.',
          size: 15,
        ),
        if (problem != null)
          Note(
            text: problem,
            action: OutlinedButton(
              onPressed: () => unawaited(book.load()),
              child: const Text('Try again'),
            ),
          ),
        if (!book.isLoaded) ...[
          if (problem == null) const Text('Loading…'),
        ] else ...[
          if (days.isEmpty)
            const _NoDays()
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [for (final one in days) _DayRow(book, one)],
            ),
          if (book.withRoom.isEmpty)
            const Muted(
              '5 days fit on a server. Remove one to add another.',
              size: 15,
            ),
          for (final server in book.servers)
            Material(
              type: MaterialType.transparency,
              child: SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Celebrate my years as a member'),
                subtitle: Text(
                  'In ${server.name}, on the day you joined. It says how many '
                  'years.',
                ),
                value: book.of(server.id).celebratesYears,
                onChanged: book.isBusy
                    ? null
                    : (isOn) =>
                          unawaited(book.celebrateYears(server.id, isOn: isOn)),
              ),
            ),
        ],
      ],
    );
  }
}

class _NoDays extends StatelessWidget {
  const _NoDays();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        border: Border.all(color: palette.line),
        borderRadius: palette.corners,
      ),
      child: const Column(
        spacing: 8,
        children: [
          Icon(celebrationIcon, size: 26),
          Text(
            'No days yet',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          Muted('Nobody else can add one for you.', size: 15),
        ],
      ),
    );
  }
}

class _DayRow extends StatelessWidget {
  const _DayRow(this.book, this.one);

  final OwnDaysBook book;
  final DayOnServer one;

  @override
  Widget build(BuildContext context) {
    final (:server, :day) = one;
    final words = StreamerScope.safeText(context, day.words);
    final date = Text(
      dayOfYear(day.month, day.day),
      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
    );
    final about = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(words, style: const TextStyle(fontSize: 16)),
        Muted(
          book.of(server.id).isOn
              ? 'In ${server.name}'
              : 'In ${server.name}, once it picks a channel for this',
        ),
      ],
    );
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: context.palette.line)),
      ),
      child: Row(
        spacing: 12,
        children: [
          if (hasLargeText(context))
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [date, about],
              ),
            )
          else ...[
            SizedBox(width: 116, child: date),
            Expanded(child: about),
          ],
          MenuAnchor(
            menuChildren: [
              MenuRow(
                icon: Icons.delete_outline,
                text: 'Remove',
                onPressed: () => unawaited(book.remove(one)),
              ),
            ],
            builder: (_, menu, _) => IconButton(
              tooltip: 'Options for $words',
              onPressed: () => menu.isOpen ? menu.close() : menu.open(),
              icon: const Icon(Icons.more_horiz),
            ),
          ),
        ],
      ),
    );
  }
}
