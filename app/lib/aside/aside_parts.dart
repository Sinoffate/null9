import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../profiles/person_picture.dart';
import '../screens/parts.dart' show Note;
import '../screens/call_places.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import '../whispers/whisper_windows.dart';
import 'step_aside.dart';

const asideIcon = Icons.call_split;

/// What the sign beside a name says.
const asideWords = 'Stepped aside';

/// Beside the name of someone whom the call does not hear now, because they talk with a few
/// others.
class AsideSign extends StatelessWidget {
  const AsideSign({super.key, required this.isOnBar});

  final bool isOnBar;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: asideWords,
    excludeFromSemantics: true,
    child: Icon(
      asideIcon,
      size: 16,
      color: isOnBar ? context.palette.listText : context.palette.text,
    ),
  );
}

/// Lets this person pick whom to step aside with. With [hasWhispers], it also leads to who
/// hears their whispers.
Future<void> showStepAside(
  BuildContext context,
  Session session, {
  bool hasWhispers = false,
}) => showCallWindow(context, _AsideWindow(session, hasWhispers: hasWhispers));

class _AsideWindow extends StatefulWidget {
  const _AsideWindow(this.session, {required this.hasWhispers});

  final Session session;
  final bool hasWhispers;

  @override
  State<_AsideWindow> createState() => _AsideWindowState();
}

class _AsideWindowState extends State<_AsideWindow> {
  final _chosen = <String>{};

  Future<void> _ask(Set<String> people) async {
    final isAsked = await widget.session.aside.ask(people);
    if (isAsked && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session.aside,
    builder: (context, _) {
      final aside = widget.session.aside;
      final palette = context.palette;
      final people = aside.candidates.toList()
        ..sort((a, b) => aside.nameOf(a).compareTo(aside.nameOf(b)));
      // Someone can leave while this is open.
      final chosen = _chosen.intersection(people.toSet());
      final isFull = chosen.length >= StepAside.mostPeople;
      final mayAsk =
          aside.isOffered &&
          !aside.isSending &&
          !aside.isAside &&
          !aside.isWaiting;
      return CallWindow(
        title: widget.hasWhispers ? 'Talk to a few' : 'Step aside',
        close: 'Cancel',
        actions: [
          FilledButton(
            onPressed: mayAsk && chosen.isNotEmpty
                ? () => unawaited(_ask(chosen))
                : null,
            child: const Text('Ask them to step aside'),
          ),
        ],
        children: [
          const Text(
            'Pick up to ${StepAside.mostPeople} people. Once someone says yes, only they '
            'hear you, and you hear the rest of the call quietly. Everyone '
            'in the call sees that you stepped aside.',
          ),
          if (people.isEmpty)
            Text(
              'Nobody else in the call can step aside now.',
              style: TextStyle(color: palette.muted),
            )
          else
            Column(
              children: [
                for (final id in people)
                  CheckboxListTile(
                    key: ValueKey(id),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                    shape: RoundedRectangleBorder(
                      borderRadius: palette.corners,
                    ),
                    selected: chosen.contains(id),
                    selectedTileColor: palette.selection,
                    secondary: PersonPicture(
                      id: id,
                      name: aside.nameOf(id),
                      size: 30,
                    ),
                    title: Text(aside.nameOf(id)),
                    value: chosen.contains(id),
                    onChanged: isFull && !chosen.contains(id)
                        ? null
                        : (_) => setState(() {
                            if (!_chosen.remove(id)) _chosen.add(id);
                          }),
                  ),
              ],
            ),
          if (aside.problem case final problem?)
            Note(isError: true, text: problem),
          if (widget.hasWhispers)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: () => showWhoHears(context),
                child: const Text('Who hears your whispers'),
              ),
            ),
        ],
      );
    },
  );
}

/// Someone asks this person to step aside. It stands where the other questions of the call do.
class AsideQuestion extends StatelessWidget {
  const AsideQuestion({super.key, required this.aside, required this.ask});

  final StepAside aside;
  final AsideAsk ask;

  @override
  Widget build(BuildContext context) {
    final name = aside.nameOf(ask.by);
    final others = aside.othersIn(ask);
    return _Panel(
      title: '$name asks you to step aside',
      picture: PersonPicture(id: ask.by, name: name, size: 32),
      lines: [
        if (others.isNotEmpty) 'Also asked: ${aside.namesOf(others)}.',
        "The call won't hear you, and you hear it quietly.",
      ],
      buttons: [
        OutlinedButton(
          onPressed: () => unawaited(aside.answer(ask, yes: false)),
          child: const Text('Not now'),
        ),
        FilledButton(
          onPressed: () => unawaited(aside.answer(ask, yes: true)),
          child: const Text('Step aside'),
        ),
      ],
    );
  }
}

/// Whom this person stepped aside with and the way back, or how it ended.
class AsidePanel extends StatelessWidget {
  const AsidePanel({super.key, required this.session, required this.onUnmute});

  final Session session;

  /// Null while this person may not.
  final VoidCallback? onUnmute;

  /// Whether there is anything to show.
  static bool isFor(StepAside aside) =>
      aside.isAside ||
      aside.isWaiting ||
      aside.note != null ||
      aside.problem != null ||
      aside.notAsked.isNotEmpty;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session.aside,
    builder: (context, _) {
      final aside = session.aside;
      if (!isFor(aside)) return const SizedBox.shrink();
      final left = aside.notAsked.isEmpty
          ? null
          : "${aside.namesOf(aside.notAsked)} can't be asked now.";
      final waiting = aside.waiting.isEmpty
          ? null
          : 'Waiting for ${aside.namesOf(aside.waiting)}.';
      if (aside.isAside) {
        return _Panel(
          title: 'Aside with ${aside.namesOf(aside.people)}',
          lines: [
            if (session.calls.state.value.aside?.isReady ?? false)
              'The call does not hear you.'
            else
              'Getting ready. Nobody hears you yet.',
            ?waiting,
            ?left,
          ],
          buttons: [
            FilledButton(
              onPressed: aside.comeBack,
              child: const Text('Come back'),
            ),
          ],
        );
      }
      if (aside.isWaiting) {
        return _Panel(
          title: 'You asked to step aside',
          lines: [?waiting, 'Until then, the call hears you.', ?left],
          buttons: [
            OutlinedButton(
              onPressed: aside.comeBack,
              child: const Text('Take it back'),
            ),
          ],
        );
      }
      final note = aside.note;
      final isMuted = note?.leavesMuted ?? false;
      return _Panel(
        title: note?.words ?? "You can't step aside now",
        lines: [
          if (isMuted) 'You are muted. The call does not hear you.',
          ?aside.problem,
          ?left,
        ],
        buttons: [
          OutlinedButton(
            onPressed: aside.closeNote,
            child: Text(isMuted ? 'Stay muted' : 'Close'),
          ),
          if (isMuted && onUnmute != null)
            FilledButton(onPressed: onUnmute, child: const Text('Unmute')),
        ],
      );
    },
  );
}

class _Panel extends StatelessWidget {
  const _Panel({
    required this.title,
    required this.lines,
    required this.buttons,
    this.picture,
  });

  final String title;
  final List<String> lines;
  final List<Widget> buttons;
  final Widget? picture;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: palette.panel,
          borderRadius: palette.corners,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 4,
          children: [
            Row(
              spacing: 10,
              children: [
                picture ?? Icon(asideIcon, size: 20, color: palette.text),
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: palette.text,
                    ),
                  ),
                ),
              ],
            ),
            for (final line in lines)
              Text(line, style: TextStyle(fontSize: 14, color: palette.muted)),
            const SizedBox(height: 4),
            Wrap(spacing: 8, runSpacing: 8, children: buttons),
          ],
        ),
      ),
    );
  }
}
