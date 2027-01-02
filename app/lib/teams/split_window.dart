import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../permissions/models.dart';
import '../permissions/parts.dart' show Muted, problemText;
import '../permissions/ranks.dart';
import '../recording/recording_parts.dart' show namesInWords;
import '../screens/call_places.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import '../waiting_list/waiting_window.dart';
import 'team_draft.dart';
import 'team_models.dart';
import 'team_parts.dart';

/// Opens the window to split this person's call into teams, or to change its teams.
///
/// With [opensWaiting], it opens at the waiting list of the call.
Future<void> showSplitWindow(
  BuildContext context,
  Session session, {
  bool opensWaiting = false,
}) async {
  // Names, ranks and callers are those of the server on screen.
  if (session.serverId != session.callServerId) {
    CallPlaces.of(context).openCall();
  }
  final call = session.callChannel;
  if (call == null) return;
  final around = session.teams.around(call);
  // Only someone who may move people can change teams that are there.
  final first = around != null && around.channel.may('move_members')
      ? around.channel
      : call;
  await showCallWindow(
    context,
    SplitWindow(
      session: session,
      channelId: first.id,
      opensWaiting: opensWaiting,
    ),
    keepsCall: true,
  );
}

/// Shuffles people into teams, and lets the person change them before anything happens.
class SplitWindow extends StatefulWidget {
  const SplitWindow({
    super.key,
    required this.session,
    required this.channelId,
    this.opensWaiting = false,
  });

  final Session session;

  /// The channel to split.
  final String channelId;

  /// Whether the waiting list is open at first, and not the teams.
  final bool opensWaiting;

  @override
  State<SplitWindow> createState() => _SplitWindowState();
}

class _SplitWindowState extends State<SplitWindow>
    with SingleTickerProviderStateMixin {
  Session get _session => widget.session;

  /// Stays while the window closes.
  late Channel _channel = _session.loadedChannel(widget.channelId)!;

  /// The channels of teams that are there already.
  late final _teams = switch (_session.teams.around(_channel)) {
    final around? when around.channel.id == widget.channelId =>
      _session.teams.channelsOf(around.split),
    _ => const <Channel>[],
  };
  late final _draft = TeamDraft(
    here: _session.callers(widget.channelId).keys.where(_session.teams.canBeIn),
    existing: [
      for (final channel in _teams)
        Team(channel.name, [
          ..._session.callers(channel.id).keys,
        ], channelId: channel.id),
    ],
  );

  /// Keeps each person's place in the order of keys while they change teams.
  final _keys = <String, GlobalKey>{};
  bool _isBusy = false;
  String? _problem;

  late final _tabs = TabController(
    length: 2,
    initialIndex: widget.opensWaiting ? 1 : 0,
    vsync: this,
  );

  /// Null where the call has no waiting list, as on an older server.
  Widget? get _tabBar => !_session.waiting.isOffered
      ? null
      : TabBar(
          controller: _tabs,
          tabs: const [
            Tab(text: 'Teams'),
            Tab(text: 'Waiting list'),
          ],
        );

  bool get _mayMove => _channel.may('move_members');

  Iterable<String> get _everyone => [
    for (final id in [widget.channelId, for (final team in _teams) team.id])
      ..._session.callers(id).keys.where(_session.teams.canBeIn),
  ];

  List<String> get _guests => [
    for (final id in _session.callers(widget.channelId).keys)
      if (!_session.teams.canBeIn(id)) _session.nameOf(id),
  ];

  @override
  void initState() {
    super.initState();
    _session.addListener(_onChange);
    _session.waiting.addListener(_onWaiting);
  }

  @override
  void dispose() {
    _session.removeListener(_onChange);
    _session.waiting.removeListener(_onWaiting);
    _tabs.dispose();
    _draft.dispose();
    super.dispose();
  }

  void _onWaiting() => setState(() {});

  void _onChange() {
    final call = _session.callChannel;
    final channel = _session.loadedChannel(widget.channelId);
    if (call == null ||
        channel == null ||
        call.id != channel.id &&
            !_teams.any((team) => team.id == call.id) &&
            call.temporary?.splitFrom != channel.id) {
      if (ModalRoute.of(context) case final route? when route.isActive) {
        Navigator.of(context).removeRoute(route);
      }
      return;
    }
    _draft.keepUp(_everyone);
    setState(() => _channel = channel);
  }

  Future<void> _act(Future<void> Function() action) async {
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      await action();
      if (mounted && (ModalRoute.of(context)?.isActive ?? false)) {
        Navigator.pop(context);
      }
      return;
    } on ApiException catch (error) {
      if (mounted) _problem = problemText(_session, error);
    }
    if (mounted) setState(() => _isBusy = false);
  }

  List<String> _namesOf(bool Function(String id) fits) => [
    for (final team in _draft.teams)
      for (final id in team.people)
        if (fits(id)) id == _session.account.id ? 'You' : _session.nameOf(id),
  ];

  bool _isSharing(String id) {
    for (final channelId in [
      widget.channelId,
      for (final team in _teams) team.id,
    ]) {
      final caller = _session.callers(channelId)[id];
      if (caller == null) continue;
      if (caller.isSharing || caller.watchGroups.isNotEmpty) return true;
    }
    return false;
  }

  /// Who is asked before they move, and how the others arrive.
  String _whatHappens() {
    final sharing = _namesOf(_isSharing);
    final guests = _guests;
    final above = _namesOf(
      (id) =>
          !_isSharing(id) &&
          id != _session.account.id &&
          !_session.outranks(Subject.person(id)),
    );
    String asked(List<String> names) =>
        names.length == 1 && names.first != 'You' ? 'is' : 'are';
    return [
      if (sharing.isNotEmpty)
        '${namesInWords(sharing)} '
            '${sharing.length == 1
                ? sharing.first == 'You'
                      ? 'share a screen'
                      : 'shares a screen'
                : 'share their screens'} '
            'and ${asked(sharing)} asked first, because moving ends it.',
      if (above.isNotEmpty)
        '${namesInWords(above)} ${asked(above)} asked first, because you do '
            'not rank above them.',
      if (sharing.isEmpty && above.isEmpty)
        'Everyone arrives in their new channel muted.'
      else
        'The others arrive in their new channel muted.',
      if (guests.isNotEmpty)
        '${namesInWords(guests)} '
            '${guests.length == 1 ? 'is a guest and stays' : 'are guests and stay'} '
            'in ${_channel.name}.',
    ].join(' ');
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_draft, _tabs]),
    builder: (context, _) {
      final isNarrow = MediaQuery.sizeOf(context).width < phoneWidth;
      final tabs = _tabBar;
      if (tabs != null && _tabs.index == 1) {
        return WaitingWindow(session: _session, tabs: tabs);
      }
      if (_everyone.toSet().length < 2) {
        return CallWindow(
          title: 'Split into teams',
          width: tabs == null ? 480 : 712,
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
          children: [
            ?tabs,
            Text(
              _guests.isEmpty
                  ? 'You are the only one in ${_channel.name}. Teams need at '
                        'least two people.'
                  : 'Only guests are with you in ${_channel.name}, and they can '
                        'be in no team.',
              style: const TextStyle(fontSize: 16, height: 1.5),
            ),
          ],
        );
      }
      final empty = _draft.emptyTeam;
      final isReady = !_isBusy && empty == null;
      void split() => _act(() => _session.teams.split(_channel, _draft.teams));
      void show() => _act(
        () => _session.api.showTeams(_channel.id, [
          for (final team in _draft.teams) Team(team.name, team.people),
        ]),
      );
      const showWords = Text('Show everyone');
      return CallWindow(
        title: 'Split into teams',
        width: 712,
        actions: [
          if (!_mayMove)
            FilledButton(onPressed: isReady ? show : null, child: showWords)
          else ...[
            if (_teams.isEmpty)
              OutlinedButton(
                onPressed: isReady ? show : null,
                child: showWords,
              ),
            FilledButton(
              onPressed: isReady ? split : null,
              child: const Text('Split up'),
            ),
          ],
        ],
        children: [
          ?tabs,
          if (!_mayMove)
            Muted(
              "You can't move people here. You can shuffle, and show everyone "
              'in ${_channel.name} who plays with whom.',
            ),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              Text(
                isNarrow ? 'Teams' : 'How many teams',
                style: const TextStyle(fontSize: 16),
              ),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  CountStepper(
                    value: _draft.count,
                    least: _draft.leastTeams,
                    most: _draft.mostTeams,
                    fewer: 'Fewer teams',
                    more: 'More teams',
                    label: '${_draft.count} teams',
                    onChanged: (count) => _draft.count = count,
                  ),
                  OutlinedButton.icon(
                    onPressed: _draft.shuffle,
                    icon: const Icon(Icons.shuffle, size: 18),
                    label: Text(isNarrow ? 'Shuffle' : 'Shuffle again'),
                  ),
                ],
              ),
            ],
          ),
          TeamColumns(
            isNarrow: isNarrow,
            children: [
              for (final (at, team) in _draft.teams.indexed)
                _column(team.name, team.people, at),
              _column('Stays in ${_channel.name}', _draft.staying, null),
            ],
          ),
          if (empty != null)
            Muted(
              '$empty needs someone. Move a person there, or take a team away.',
            )
          else if (_mayMove)
            Muted(_whatHappens()),
          if (_mayMove && _session.waiting.list != null)
            Muted(
              'The waiting list stays in ${_channel.name}. Whoever is not back '
              'there within 10 minutes is taken off it.',
            ),
          if (_problem case final problem?) Problem(problem),
        ],
      );
    },
  );

  Widget _column(String title, List<String> people, int? team) => TeamColumn(
    title: title,
    isTeam: team != null,
    accepts: (id) => _draft.mayMove(id, team),
    onMoved: (id) => _draft.move(id, team),
    children: [
      for (final (at, id) in people.indexed)
        TeamPerson(
          key: _keys[id] ??= GlobalKey(),
          session: _session,
          id: id,
          place: '$title, ${at + 1} of ${people.length}',
          isSharing: _isSharing(id),
          places: [
            for (final (at, other) in _draft.teams.indexed)
              if (_draft.mayMove(id, at))
                (
                  text: 'Move to ${other.name}',
                  onPressed: () => _draft.move(id, at),
                ),
            if (_draft.mayMove(id, null))
              (
                text: 'Stay in ${_channel.name}',
                onPressed: () => _draft.move(id, null),
              ),
          ],
          onStep: (step) => _step(id, step),
        ),
    ],
  );

  /// To the team before or after. Those who stay come last.
  void _step(String id, int step) {
    final last = _draft.count;
    final to = (_draft.teamOf(id) ?? last) + step;
    if (to < 0 || to > last) return;
    _draft.move(id, to == last ? null : to);
  }
}

/// A team, or those who stay. Someone can be dropped on it.
class TeamColumn extends StatelessWidget {
  const TeamColumn({
    super.key,
    required this.title,
    required this.isTeam,
    required this.accepts,
    required this.onMoved,
    required this.children,
  });

  final String title;
  final bool isTeam;
  final bool Function(String id) accepts;
  final ValueChanged<String> onMoved;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => DragTarget<String>(
    onWillAcceptWithDetails: (details) => accepts(details.data),
    onAcceptWithDetails: (details) => onMoved(details.data),
    builder: (context, over, _) {
      final palette = context.palette;
      final content = Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 6,
          children: [
            Semantics(
              header: true,
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: isTeam ? palette.listText : palette.text,
                ),
              ),
            ),
            ...children,
            // Something to drop a person on.
            if (children.isEmpty) const SizedBox(height: 44),
          ],
        ),
      );
      return CustomPaint(
        foregroundPainter: _Edge(
          over.isNotEmpty
              ? palette.accent
              : isTeam
              ? null
              : palette.muted,
          radius: palette.corners.topLeft.x,
          isDashed: over.isEmpty,
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: isTeam ? palette.selection : null,
            borderRadius: palette.corners,
          ),
          child: content,
        ),
      );
    },
  );
}

class _Edge extends CustomPainter {
  const _Edge(this.colour, {required this.radius, required this.isDashed});

  /// Null for none.
  final Color? colour;
  final double radius;
  final bool isDashed;

  @override
  void paint(Canvas canvas, Size size) {
    final colour = this.colour;
    if (colour == null) return;
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = isDashed ? 1 : 2
      ..color = colour;
    final edge = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(0.5),
          Radius.circular(radius),
        ),
      );
    if (!isDashed) return canvas.drawPath(edge, pen);
    for (final line in edge.computeMetrics()) {
      for (var at = 0.0; at < line.length; at += 7) {
        canvas.drawPath(line.extractPath(at, at + 4), pen);
      }
    }
  }

  @override
  bool shouldRepaint(_Edge old) =>
      old.colour != colour || old.radius != radius || old.isDashed != isDashed;
}

/// Someone in the window, who can be dragged, moved with the arrow keys, or from a menu.
class TeamPerson extends StatefulWidget {
  const TeamPerson({
    required GlobalKey super.key,
    required this.session,
    required this.id,
    required this.place,
    required this.isSharing,
    required this.places,
    required this.onStep,
  });

  final Session session;
  final String id;

  /// Where they are, for a screen reader.
  final String place;
  final bool isSharing;

  /// Where they can go.
  final List<({String text, VoidCallback onPressed})> places;
  final ValueChanged<int> onStep;

  @override
  State<TeamPerson> createState() => _TeamPersonState();
}

class _TeamPersonState extends State<TeamPerson> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _step(int step) {
    widget.onStep(step);
    // It has another place in the window now.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final TeamPerson(:session, :id, :place, :isSharing, :places) = widget;
    final palette = context.palette;
    final isTouch = Theme.of(context).platform == TargetPlatform.android;
    final name = TeamName(session: session, id: id);
    final handle = Icon(Icons.drag_indicator, size: 20, color: palette.muted);
    Widget draggable(Widget child) => Draggable<String>(
      data: id,
      feedback: Material(
        color: palette.main,
        elevation: 4,
        borderRadius: palette.corners,
        child: SizedBox(
          width: 200,
          child: Padding(padding: const EdgeInsets.all(8), child: name),
        ),
      ),
      child: child,
    );
    final row = MenuAnchor(
      menuChildren: [
        for (final place in places)
          MenuItemButton(onPressed: place.onPressed, child: Text(place.text)),
      ],
      builder: (context, menu, _) => Semantics(
        container: true,
        button: true,
        label: [
          nameAmong(session, id),
          place,
          if (isSharing) 'shares a screen',
        ].join(', '),
        excludeSemantics: true,
        onTap: menu.open,
        child: Material(
          color: palette.main,
          borderRadius: palette.corners,
          // Inside the menu's own shortcuts, which would only move the focus.
          child: CallbackShortcuts(
            bindings: {
              for (final (key, step) in [
                (LogicalKeyboardKey.arrowRight, 1),
                (LogicalKeyboardKey.arrowDown, 1),
                (LogicalKeyboardKey.arrowLeft, -1),
                (LogicalKeyboardKey.arrowUp, -1),
              ])
                SingleActivator(key): () => _step(step),
            },
            child: InkWell(
              focusNode: _focus,
              borderRadius: palette.corners,
              onTap: () => menu.isOpen ? menu.close() : menu.open(),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: isTouch ? 48 : 42),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Row(
                    spacing: 4,
                    children: [
                      if (isTouch)
                        // Only the handle, so that the rest scrolls.
                        draggable(SizedBox.square(dimension: 44, child: handle))
                      else
                        handle,
                      const SizedBox(width: 2),
                      Expanded(child: name),
                      if (isSharing)
                        Icon(Icons.monitor, size: 18, color: palette.muted),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return isTouch ? row : draggable(row);
  }
}
