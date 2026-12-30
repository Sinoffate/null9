import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../permissions/timeouts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'models.dart';

/// The sign for everything about guests.
const guestIcon = Icons.confirmation_number_outlined;

/// The blue of what asks nobody for anything. No theme changes it, but it stays readable.
Color guestColour(Palette palette, {bool isOnList = false}) => Palette.signOn(
  isOnList ? palette.list : palette.panel,
  const Color(0xFF9FD4FF),
);

/// When a pass ends, within a sentence: "23:20", or "tomorrow 18:20" if that could be taken
/// for a time that has passed.
String clockText(BuildContext context, DateTime time) =>
    time.difference(DateTime.now()).abs() < const Duration(hours: 12)
    ? TimeOfDay.fromDateTime(time).format(context)
    : momentText(context, time).replaceFirst('T', 't');

/// Says beside a name that this person is a guest, and whose.
///
/// It is always drawn like this and never a part of the name, so that nobody can type one.
class GuestMark extends StatelessWidget {
  const GuestMark(this.sign, {super.key, this.isOnList = false});

  final GuestSign sign;

  /// Whether it stands on the colour of the list of channels.
  final bool isOnList;

  /// The mark of [userId]. Null for anyone who is no guest.
  static Widget? of(Session session, String userId, {bool isOnList = false}) =>
      switch (session.guestSignOf(userId)) {
        final sign? => GuestMark(sign, isOnList: isOnList),
        null => null,
      };

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final colour = guestColour(palette, isOnList: isOnList);
    return Tooltip(
      message: sign.text,
      excludeFromSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          border: Border.all(color: colour),
          borderRadius: BorderRadius.circular(11),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 5,
          children: [
            Icon(guestIcon, size: 14, color: colour),
            // The name of the member gives way, and never the word "Guest".
            Flexible(
              child: Text(
                sign.text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: colour,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A name with the mark below it, where someone is a guest.
class NameWithMark extends StatelessWidget {
  const NameWithMark({
    super.key,
    required this.session,
    required this.userId,
    required this.child,
    this.isOnList = false,
  });

  final Session session;
  final String userId;

  /// The name.
  final Widget child;
  final bool isOnList;

  @override
  Widget build(BuildContext context) =>
      switch (GuestMark.of(session, userId, isOnList: isOnList)) {
        final mark? => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 2,
          children: [child, mark],
        ),
        null => child,
      };
}

/// Says for a moment that a guest came into the call in [channel].
class GuestArrivals extends StatefulWidget {
  const GuestArrivals({
    super.key,
    required this.session,
    required this.channel,
  });

  final Session session;
  final Channel channel;

  static const time = Duration(seconds: 10);

  @override
  State<GuestArrivals> createState() => _GuestArrivalsState();
}

class _GuestArrivalsState extends State<GuestArrivals> {
  Set<String> _known = const {};
  final Map<String, Timer> _new = {};

  Set<String> _guestsNow() => {
    for (final id in widget.session.callers(widget.channel.id).keys)
      if (id != widget.session.account.id &&
          widget.session.guestSignOf(id) != null)
        id,
  };

  @override
  void initState() {
    super.initState();
    _known = _guestsNow();
    widget.session.addListener(_look);
  }

  void _look() {
    final now = _guestsNow();
    final fresh = now.difference(_known);
    final gone = _known.difference(now);
    _known = now;
    if (fresh.isEmpty && !gone.any(_new.containsKey)) return;
    setState(() {
      for (final id in gone) {
        _new.remove(id)?.cancel();
      }
      for (final id in fresh) {
        _new[id] = Timer(
          GuestArrivals.time,
          () => setState(() => _new.remove(id)),
        );
      }
    });
  }

  @override
  void dispose() {
    widget.session.removeListener(_look);
    for (final timer in _new.values) {
      timer.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final id in _new.keys)
          if (widget.session.guestSignOf(id) case final sign?)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Semantics(
                container: true,
                liveRegion: true,
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    border: Border.all(color: palette.line),
                    borderRadius: palette.corners,
                  ),
                  child: Row(
                    spacing: 12,
                    children: [
                      Icon(guestIcon, color: guestColour(palette)),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${widget.session.nameOf(id)} came in',
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              [
                                sign.text,
                                if (sign.until case final until?)
                                  'until ${clockText(context, until)}',
                              ].join(', '),
                              style: TextStyle(
                                fontSize: 14,
                                color: palette.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
      ],
    );
  }
}
