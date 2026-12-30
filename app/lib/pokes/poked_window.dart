import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../profiles/person_picture.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import '../whispers/whisper_windows.dart';
import 'poke_dialog.dart';
import 'received_pokes.dart';

/// Shows who poked this person, until they close it. Pokes that arrive meanwhile join it.
Future<void> showPokedWindow(
  BuildContext context,
  Session session,
  ReceivedPokes pokes,
) => showDialog<void>(
  context: context,
  // It opens by itself, so a click that was meant for something else must not close it.
  barrierDismissible: false,
  builder: (_) => _PokedWindow(session: session, pokes: pokes),
);

class _PokedWindow extends StatefulWidget {
  const _PokedWindow({required this.session, required this.pokes});

  final Session session;
  final ReceivedPokes pokes;

  @override
  State<_PokedWindow> createState() => _PokedWindowState();
}

class _PokedWindowState extends State<_PokedWindow> {
  // Who was there last stays while it closes.
  late List<PokesFrom> _people = widget.pokes.people;

  @override
  void initState() {
    super.initState();
    widget.pokes.addListener(_onChange);
  }

  @override
  void dispose() {
    widget.pokes.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    final people = widget.pokes.people;
    if (people.isNotEmpty) return setState(() => _people = people);
    // Another window can be on top of this one.
    if (ModalRoute.of(context) case final route? when route.isActive) {
      Navigator.of(context).removeRoute(route);
    }
  }

  Future<void> _pokeBack(PokesFrom from) async {
    // Streamer mode can take this window away meanwhile.
    final pokes = widget.pokes;
    final isDone = await showPokeDialog(
      context,
      widget.session,
      serverId: from.last.serverId,
      userId: from.last.userId,
      name: from.last.name,
    );
    if (isDone) pokes.remove(from.last.userId);
  }

  void _block(PokesFrom from) {
    final userId = from.last.userId;
    final session = widget.session;
    unawaited(
      keepWhisperChoice(
        context,
        () => session.setWhispersBlocked(userId, blocked: true),
        done:
            "${from.last.name} can't poke you or whisper to you any more. "
            'You can undo that in their menu.',
      ),
    );
    widget.pokes.remove(userId);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session,
    builder: (context, _) => AlertDialog(
      scrollable: true,
      title: Text(
        _people.length == 1
            ? '${_people.single.last.name} poked you'
            : '${_people.length} people poked you',
      ),
      content: SizedBox(
        width: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 20,
          // The newest is on top.
          children: [for (final from in _people.reversed) _person(from)],
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    ),
  );

  Widget _person(PokesFrom from) {
    final palette = context.palette;
    final name = from.last.name;
    final time = MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(from.at),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 14,
      children: [
        PersonPicture(id: from.last.userId, name: name, size: 40),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              Text(
                name,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              // Someone could take the name of another person, but not their username.
              if (from.last.username case final username?
                  when username.toLowerCase() != name.toLowerCase())
                Text(
                  '@$username',
                  style: TextStyle(fontSize: 14, color: palette.muted),
                ),
              for (final message in from.messages)
                Text(message, style: const TextStyle(fontSize: 16)),
              Text(
                from.count == 1
                    ? 'At $time'
                    : '${from.count} times, last at $time',
                style: TextStyle(fontSize: 14, color: palette.muted),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (widget.session.mayPoke(
                    from.last.userId,
                    serverId: from.last.serverId,
                  ))
                    OutlinedButton(
                      onPressed: () => unawaited(_pokeBack(from)),
                      child: Text(
                        'Poke back',
                        semanticsLabel: 'Poke $name back',
                      ),
                    ),
                  TextButton(
                    onPressed: () => _block(from),
                    child: Text(
                      'Block pokes and whispers',
                      semanticsLabel: 'Block pokes and whispers from $name',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
