import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../counters/counter_windows.dart';
import '../counters/counter_words.dart';
import '../counters/counters_scope.dart';
import '../permissions/parts.dart' show attempt;
import '../predictions/prediction_card.dart' show predictionIcon;
import '../predictions/prediction_places.dart';
import '../screens/call_places.dart';
import '../rounds/ready_card.dart' show doInRound;
import '../state/session.dart';
import '../tabletop/table_parts.dart' show diceIcon;
import '../teams/split_window.dart';
import '../theme/palette.dart';
import '../timer/start_timer.dart';
import '../whiteboard/board_in_call.dart';
import '../watch_together/start_video.dart';

/// Something that the people in a call can do together.
typedef CallActivity = ({
  IconData icon,
  String text,

  /// Why it can't be started now. Null if it can.
  String? whyNot,
  void Function(BuildContext context) start,
});

/// Some of them under one heading.
typedef ActivityGroup = ({String title, List<CallActivity> activities});

/// Whether this person's call has activities at all.
bool _hasActivities(Session session) =>
    session.triesLater &&
    session.callChannel != null &&
    session.calls.state.value.phase == CallPhase.inCall;

/// Opens the dice and the list of turns. Null if the server of the call has none.
CallActivity? _tableOf(Session session) =>
    !(session.callServer?.hasDice ?? false)
    ? null
    : (
        icon: diceIcon,
        text: 'Dice and turns',
        whyNot: null,
        start: (context) => CallPlaces.of(context).openTable(),
      );

/// Asks everyone at once, without a window. Null if the server of the call can't.
CallActivity? _readyOf(Session session) {
  final rounds = session.rounds;
  if (!rounds.isOffered) return null;
  return (
    icon: Icons.check_circle_outline,
    text: 'Ready check',
    whyNot: rounds.whyNotStart,
    start: (context) => unawaited(doInRound(context, rounds.start)),
  );
}

/// Opens a whiteboard, or shows the one that is open. Null if the server of the call has none.
CallActivity? whiteboardOf(Session session) {
  final channel = session.callChannel;
  if (channel == null ||
      !_hasActivities(session) ||
      !(session.callServer?.hasBoards ?? false) ||
      session.connectBoard == null) {
    return null;
  }
  final isOpen = session.boardOf(channel.id) != null;
  return (
    icon: boardIcon,
    text: 'Whiteboard',
    whyNot: isOpen || channel.may('send_messages')
        ? null
        : 'Opening one takes the permission to write here',
    start: (context) => openWhiteboard(context, session),
  );
}

/// Asks who wins, or what else will happen.
CallActivity? _predictionIn(
  Session session,
  String channelId, {
  required bool isInCall,
}) => !session.hasPredictions(channelId)
    ? null
    : (
        icon: predictionIcon,
        text: 'Prediction',
        whyNot: whyNotAsk(session, channelId),
        start: (context) =>
            unawaited(askIn(context, session, channelId, isInCall: isInCall)),
      );

/// What changes the list of activities.
Listenable _changesOf(Session session) => Listenable.merge([
  session,
  session.calls.state,
  session.calls.watching.state,
  session.predictions,
  session.timer,
  session.rounds,
]);

/// What someone can do with those who watch their stream, while they are in no call. In a
/// call, [activitiesOf] has it all.
List<ActivityGroup> _besideStream(Session session) {
  final own = session.calls.watching.state.value.own;
  if (session.callChannel != null || own?.streamId == null) return const [];
  final activities = [?_predictionIn(session, own!.channelId, isInCall: false)];
  return [
    if (activities.isNotEmpty)
      (title: 'For everyone who watches', activities: activities),
  ];
}

/// Null if the server of the call has no timers.
CallActivity? _timingOf(Session session) {
  final timers = session.timer;
  if (!timers.isOffered) return null;
  return (
    icon: Icons.timer_outlined,
    text: 'Start a timer',
    whyNot: timers.whyNotStart,
    start: (context) => unawaited(showStartTimer(context)),
  );
}

/// Null if the server of the call has no counters, or this person may not add one.
CallActivity? _counterOf(Session session) {
  final channel = session.callChannel!;
  if (!session.hasCountersIn(channel.id) || !mayCount(channel)) return null;
  return (
    icon: counterIcon,
    text: 'Counter',
    whyNot: null,
    start: (context) => unawaited(showAddCounter(context, session, channel)),
  );
}

/// Opens the window for teams. Null if the server of the call has none.
CallActivity? splittingOf(Session session) {
  final teams = session.teams;
  if (!_hasActivities(session) || !teams.isKnown) return null;
  final channel = session.callChannel!;
  final around = teams.around(channel);
  final calls = session.peopleInCalls(session.callServerId!);
  final people = {
    ...?calls[(around?.channel ?? channel).id],
    if (around != null)
      for (final team in around.split.teams) ...?calls[team],
  };
  return (
    icon: Icons.people_outline,
    text: 'Split into teams',
    whyNot: people.length < 2
        ? 'You are the only one here'
        : people.where(teams.canBeIn).length < 2
        ? 'Guests can be in no team'
        : null,
    start: (context) => unawaited(showSplitWindow(context, session)),
  );
}

/// Null if there is nobody to bring back, or this person may not.
CallActivity? _endingOf(Session session) {
  final around = session.teams.around(session.callChannel!);
  if (around == null ||
      around.split.isEnding ||
      !around.channel.may('move_members')) {
    return null;
  }
  return (
    icon: Icons.home_outlined,
    text: 'Bring everyone back',
    whyNot: null,
    start: (context) => unawaited(
      attempt(context, session, () => session.teams.bringBack(around.channel)),
    ),
  );
}

/// Starts a video that everyone watches at the same moment. Null if the server of the call is
/// too old for that.
CallActivity? _videoOf(Session session) {
  final channel = session.callChannel;
  if (channel == null || !session.hasVideos(channel.id)) return null;
  return (
    icon: Icons.ondemand_video,
    text: 'Watch together',
    whyNot: mayStartVideoIn(channel)
        ? null
        : 'You may not stream with sound here.',
    start: (context) async {
      final places = CallPlaces.of(context);
      final video = await showStartVideo(context, session, channels: [channel]);
      if (video != null) places.openStream(video.id);
    },
  );
}

/// What can be done together in this person's call. A new activity joins one of the groups
/// here, and then stands in every interface. Empty groups are left out.
List<ActivityGroup> activitiesOf(Session session) => !_hasActivities(session)
    ? const []
    : [
        for (final ActivityGroup group in [
          (
            title: 'For the evening',
            activities: [
              ?_readyOf(session),
              ?splittingOf(session),
              ?_endingOf(session),
              ?_timingOf(session),
            ],
          ),
          (
            title: 'Play',
            activities: [
              ?_tableOf(session),
              ?_predictionIn(session, session.callChannel!.id, isInCall: true),
            ],
          ),
          (
            title: 'Together',
            activities: [
              ?_videoOf(session),
              ?whiteboardOf(session),
              ?_counterOf(session),
            ],
          ),
        ])
          if (group.activities.isNotEmpty) group,
      ];

/// Opens the menu of activities, at the bottom of a call's page or beside the own stream.
class ActivitiesButton extends StatelessWidget {
  const ActivitiesButton({super.key, required this.session})
    : _groupsOf = activitiesOf;

  /// For someone who streams without a call. It is empty for everyone else.
  const ActivitiesButton.besideStream({super.key, required this.session})
    : _groupsOf = _besideStream;

  final Session session;
  final List<ActivityGroup> Function(Session session) _groupsOf;

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: _changesOf(session), builder: _build);

  Widget _build(BuildContext context, Widget? _) {
    final groups = _groupsOf(session);
    if (groups.isEmpty) return const SizedBox.shrink();
    return MenuAnchor(
      menuChildren: [
        for (final group in groups) ..._entries(context, group, (_) {}),
      ],
      builder: (context, menu, _) => OutlinedButton.icon(
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        icon: const Icon(Icons.sports_esports_outlined, size: 18),
        label: const Text('Activities'),
      ),
    );
  }
}

/// The heading and entries of [group]. [before] runs before one of them starts.
List<Widget> _entries(
  BuildContext context,
  ActivityGroup group,
  void Function(CallActivity activity) before,
) {
  final muted = TextStyle(fontSize: 14, color: context.palette.muted);
  return [
    Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Semantics(header: true, child: Text(group.title, style: muted)),
    ),
    for (final activity in group.activities)
      MenuItemButton(
        leadingIcon: Icon(activity.icon),
        onPressed: activity.whyNot != null
            ? null
            : () {
                before(activity);
                activity.start(context);
              },
        child: switch (activity.whyNot) {
          final reason? => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(activity.text),
              Text(reason, style: muted),
            ],
          ),
          null => Text(activity.text),
        },
      ),
  ];
}

/// The same as a sheet from the bottom, for a phone. The buttons of the call stay below it.
Future<void> showActivities(BuildContext context, Session session) {
  final phone = CallPlaces.of(context).sheet;
  if (phone.hasPlace) {
    return phone.show(
      _ActivitiesSheet(session: session, starter: context, close: phone.close),
    );
  }
  // Elsewhere the buttons of the call stand beside it.
  return showCallWindow(
    context,
    _ActivitiesWindow(session: session, starter: context),
    keepsCall: true,
  );
}

class _ActivitiesWindow extends StatelessWidget {
  const _ActivitiesWindow({required this.session, required this.starter});

  final Session session;

  /// Where activities start from, because the window is gone by then.
  final BuildContext starter;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _changesOf(session),
    builder: (context, _) {
      final groups = activitiesOf(session);
      if (groups.isEmpty) {
        // The call is over.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted && (ModalRoute.isCurrentOf(context) ?? false)) {
            Navigator.pop(context);
          }
        });
      }
      return CallWindow(
        title: 'Activities',
        children: [
          for (final group in groups)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: _entries(starter, group, (_) => Navigator.pop(context)),
            ),
        ],
      );
    },
  );
}

class _ActivitiesSheet extends StatelessWidget {
  const _ActivitiesSheet({
    required this.session,
    required this.starter,
    required this.close,
  });

  final Session session;

  /// Where activities start from, because the sheet is gone by then.
  final BuildContext starter;
  final VoidCallback close;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(12, 20, 12, 12),
    child: ListenableBuilder(
      listenable: _changesOf(session),
      builder: (_, _) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
            child: Semantics(
              header: true,
              child: Text('Activities', style: context.palette.heading(22)),
            ),
          ),
          for (final group in activitiesOf(session))
            ..._entries(starter, group, (_) => close()),
        ],
      ),
    ),
  );
}
