import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../events/event_words.dart' show eventsIcon;
import '../events/plan_window.dart';
import '../screens/menu_parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'plan_window.dart';
import 'tournament_parts.dart';
import 'tournaments_tab.dart';

/// Whether the person may plan anything on the server on screen.
bool mayPlanAnything(Session session) =>
    session.canPlanEvents || session.channelsForTournaments.isNotEmpty;

/// Plans an event or a tournament. Opens the window at once if only one of them is possible.
class PlanButton extends StatelessWidget {
  const PlanButton(this.session, {super.key});

  final Session session;

  @override
  Widget build(BuildContext context) {
    void event() => unawaited(showPlanWindow(context, session));
    void tournament() => unawaited(planTournament(context, session));
    Widget button(String text, VoidCallback onPressed) => FilledButton.icon(
      onPressed: onPressed,
      icon: const Icon(Icons.add, size: 20),
      label: Text(text),
    );
    if (session.channelsForTournaments.isEmpty) {
      return button('Plan an event', event);
    }
    if (!session.canPlanEvents) return button('Plan a tournament', tournament);
    return MenuAnchor(
      menuChildren: [
        MenuRow(icon: eventsIcon, text: 'An event…', onPressed: event),
        MenuRow(
          icon: tournamentIcon,
          text: 'A tournament…',
          onPressed: tournament,
        ),
      ],
      builder: (context, menu, _) =>
          button('Plan', () => menu.isOpen ? menu.close() : menu.open()),
    );
  }
}

/// The page "Events": the events, and the tournaments behind a tab of their own.
class EventsTabs extends StatelessWidget {
  const EventsTabs({
    super.key,
    required this.session,
    required this.events,
    this.hasButton = false,
  });

  final Session session;
  final Widget events;

  /// Whether the button to plan something stands below. The title has it otherwise.
  final bool hasButton;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([session, session.tournaments]),
    builder: (context, _) {
      final palette = context.palette;
      final tournaments = session.tournaments;
      final hasBoth = session.showsTournaments && session.showsEvents;
      final isOnTab =
          session.showsTournaments && (tournaments.isOnTab || !hasBoth);
      final showsOne = isOnTab && tournaments.openOn(session.serverId!) != null;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // A phone has little room, and its tournament has a way back to the list.
          if (hasBoth && !(hasButton && showsOne))
            Padding(
              padding: EdgeInsets.fromLTRB(palette.inset, 0, palette.inset, 8),
              child: Row(
                spacing: 4,
                children: [
                  _Tab(
                    text: 'Events',
                    isOpen: !isOnTab,
                    onTap: () => tournaments.isOnTab = false,
                  ),
                  _Tab(
                    text: 'Tournaments',
                    isOpen: isOnTab,
                    onTap: () => tournaments.isOnTab = true,
                  ),
                ],
              ),
            ),
          Expanded(child: isOnTab ? TournamentsTab(session: session) : events),
          if (hasButton && mayPlanAnything(session) && !showsOne)
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: palette.line)),
              ),
              child: PlanButton(session),
            ),
        ],
      );
    },
  );
}

class _Tab extends StatelessWidget {
  const _Tab({required this.text, required this.isOpen, required this.onTap});

  final String text;
  final bool isOpen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      container: true,
      button: true,
      selected: isOpen,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  width: 3,
                  color: isOpen ? palette.warning : Colors.transparent,
                ),
              ),
            ),
            child: Center(
              widthFactor: 1,
              child: Text(
                text,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: isOpen ? FontWeight.bold : null,
                  color: isOpen ? palette.text : palette.muted,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
