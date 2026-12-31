import 'dart:async';
import 'dart:math';

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../permissions/parts.dart';
import '../profiles/person_picture.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../state/timeline.dart';
import '../theme/palette.dart';
import 'models.dart';
import 'tournament_parts.dart';
import 'tournament_words.dart';

/// Asks for everything that a tournament needs, starts it on the server on screen and opens
/// it. True once it is there.
Future<bool> planTournament(
  BuildContext context,
  Session session, {
  Random? random,
}) async {
  if (session.channelsForTournaments.isEmpty) return false;
  return await showDialog<bool>(
        context: context,
        // A click beside it must not throw the list away.
        barrierDismissible: false,
        builder: (_) => _PlanWindow(session, random ?? Random()),
      ) ??
      false;
}

/// One line of the list. A key of its own keeps it apart from another guest with that name.
class _Line {
  _Line(this.entrant);

  Entrant entrant;
  final focus = FocusNode();
}

class _PlanWindow extends StatefulWidget {
  const _PlanWindow(this.session, this.random);

  final Session session;
  final Random random;

  @override
  State<_PlanWindow> createState() => _PlanWindowState();
}

class _PlanWindowState extends State<_PlanWindow> {
  Session get _session => widget.session;

  final _title = TextEditingController();

  /// The person can look at another server before it is there.
  late final String _serverId;
  late Channel _channel =
      _session.channelsForTournaments
          .where((channel) => channel.id == _session.channel?.id)
          .firstOrNull ??
      _session.channelsForTournaments.first;
  TournamentKind _kind = TournamentKind.loserIsOut;
  bool _hasTeams = false;
  bool _playersReport = true;
  final List<_Line> _lines = [];

  /// On a phone, who plays comes after the rest.
  bool _isAtList = false;
  bool _isBusy = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _serverId = _session.serverId!;
    _session.channelPeople.show(_channel.id);
  }

  @override
  void dispose() {
    _session.channelPeople.hide(_channel.id);
    _title.dispose();
    for (final line in _lines) {
      line.focus.dispose();
    }
    super.dispose();
  }

  Set<String> get _inIt => {for (final line in _lines) ...line.entrant.userIds};

  /// Whether someone can see the channel. True as long as that is not known, because the
  /// server checks it too.
  bool _canSee(String userId) =>
      _session.channelPeople.of(_channel.id)?.contains(userId) ?? true;

  bool get _isBracket => _kind == TournamentKind.loserIsOut;
  bool get _isFull => _lines.length >= mostEntrants;

  void _choose(Channel channel) => setState(() {
    _session.channelPeople
      ..show(channel.id)
      ..hide(_channel.id);
    _channel = channel;
  });

  void _change(VoidCallback change) => setState(() {
    change();
    _problem = null;
  });

  void _chooseTeams(bool hasTeams) {
    if (hasTeams == _hasTeams) return;
    _change(() {
      _hasTeams = hasTeams;
      // What was there is of the other kind.
      _lines.clear();
    });
  }

  void _shuffle() => _change(() => _lines.shuffle(widget.random));

  /// Those in the person's call who are not in the list yet.
  List<String> get _inCall => [
    for (final id in _session.callersInCall.keys)
      if (_session.memberOf(id) != null && !_inIt.contains(id) && _canSee(id))
        id,
  ];

  void _addCall() => _change(() {
    for (final id in _inCall.take(mostEntrants - _lines.length)) {
      _lines.add(_Line(Entrant(userIds: [id])));
    }
    _lines.shuffle(widget.random);
  });

  Future<void> _add([_Line? line]) async {
    if (!_hasTeams) {
      await showDialog<void>(
        context: context,
        builder: (_) => _AddPeople(
          session: _session,
          canSee: _canSee,
          isIn: _inIt.contains,
          mayAdd: () => !_isFull,
          onAdd: (entrant) => _change(() => _lines.add(_Line(entrant))),
        ),
      );
      return;
    }
    final team = await showDialog<Entrant>(
      context: context,
      builder: (_) => _TeamWindow(
        session: _session,
        team: line?.entrant,
        people: [
          for (final member in _session.members)
            if ((line?.entrant.userIds.contains(member.id) ?? false) ||
                !_inIt.contains(member.id) && _canSee(member.id))
              member,
        ],
      ),
    );
    if (team == null || !mounted) return;
    _change(() {
      if (line == null) {
        _lines.add(_Line(team));
      } else {
        line.entrant = team;
      }
    });
  }

  void _move(int from, int to) {
    if (to < 0 || to >= _lines.length) return;
    _change(() => _lines.insert(to, _lines.removeAt(from)));
  }

  /// A second press can come before the list is drawn again, so this looks up the place.
  void _step(_Line line, int by) {
    final at = _lines.indexOf(line);
    _move(at, at + by);
  }

  /// Why it can't start yet. Null if it can.
  String? get _missing {
    final hasName = _title.text.trim().isNotEmpty;
    if (_lines.length < fewestEntrants) {
      final enough =
          'dd at least $fewestEntrants ${_hasTeams ? 'teams' : 'people'}';
      return hasName ? 'A$enough first.' : 'Give it a name, and a$enough.';
    }
    if (!hasName) return 'Give it a name first.';
    if (!_inIt.every(_canSee)) {
      return 'Someone in the list can\'t see ${_channel.name}.';
    }
    return null;
  }

  Future<void> _start() async {
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    final title = _title.text.trim();
    final channel = _channel;
    final tournaments = _session.tournaments;
    final Tournament made;
    try {
      made = await tournaments.change(
        (api) => api.create(
          channel.id,
          title: title,
          kind: _kind,
          entrants: [for (final line in _lines) line.entrant],
        ),
      );
    } on ApiException catch (error) {
      if (!mounted) return;
      return setState(() {
        _isBusy = false;
        _problem = error.message;
      });
    }
    // It is there now. Whoever runs it can still turn this on in it.
    if (_playersReport) {
      try {
        await tournaments.change(
          (api) => api.letPlayersReport(made.id, on: true),
        );
      } on ApiException {
        // The switch in the tournament shows how it is.
      }
    }
    unawaited(_say(channel, made.title));
    tournaments
      ..changed(_serverId, made.id)
      ..open(_serverId, made.id);
    if (!mounted) return;
    // Another window can be on top of this one.
    if (ModalRoute.of(context) case final route? when route.isActive) {
      Navigator.of(context).removeRoute(route, true);
    }
  }

  /// Tells the channel. The tournament is there without it too.
  Future<void> _say(Channel channel, String title) async {
    try {
      await _session.api.send(
        channel.id,
        body:
            '$title has started. '
            '${_session.showsEvents ? 'It is in Events, under Tournaments.' : 'It is in Events.'}',
        nonce: PendingMessage.newNonce(),
      );
    } on ApiException {
      // Everyone finds it on the page.
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_session, _session.channelPeople]),
    builder: (context, _) {
      final isNarrow = MediaQuery.sizeOf(context).width < 860;
      final showsList = !isNarrow || _isAtList;
      final window = AlertDialog(
        title: const Text('Plan a tournament'),
        content: SizedBox(
          width: isNarrow ? 420 : 780,
          // The list scrolls in it, so it can't be as high as it likes.
          height: 480,
          child: isNarrow
              ? (_isAtList ? _who() : SingleChildScrollView(child: _about()))
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 24,
                  children: [
                    SizedBox(
                      width: 330,
                      child: SingleChildScrollView(child: _about()),
                    ),
                    Expanded(child: _who()),
                  ],
                ),
        ),
        actions: [
          if (isNarrow && _isAtList)
            TextButton(
              onPressed: _isBusy
                  ? null
                  : () => setState(() => _isAtList = false),
              child: const Text('Back'),
            )
          else
            TextButton(
              onPressed: _isBusy ? null : () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
          if (showsList)
            FilledButton.icon(
              onPressed: _isBusy || _missing != null ? null : _start,
              icon: const Icon(tournamentIcon, size: 18),
              label: const Text('Start it'),
            )
          else
            FilledButton(
              onPressed: _title.text.trim().isEmpty
                  ? null
                  : () => setState(() => _isAtList = true),
              child: const Text('Who plays'),
            ),
        ],
      );
      // What is on its way to the server can't change any more.
      return PopScope(
        canPop: !_isBusy,
        child: IgnorePointer(
          ignoring: _isBusy,
          child: ExcludeFocus(excluding: _isBusy, child: window),
        ),
      );
    },
  );

  Widget _about() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 18,
    children: [
      Semantics(
        label: 'Name',
        child: TextField(
          controller: _title,
          autofocus: true,
          inputFormatters: [LengthLimitingTextInputFormatter(longestTitle)],
          onChanged: (_) => _change(() {}),
          decoration: const InputDecoration(
            labelText: 'Name',
            hintText: 'Rocket League cup',
          ),
        ),
      ),
      Choices(
        label: 'How',
        all: const {
          TournamentKind.loserIsOut: 'The loser is out',
          TournamentKind.everyone: 'Everyone plays everyone',
        },
        chosen: _kind,
        onChosen: (kind) => _change(() => _kind = kind),
      ),
      Choices(
        label: 'Who plays',
        all: const {false: 'People', true: 'Teams'},
        chosen: _hasTeams,
        onChosen: _chooseTeams,
      ),
      DropdownButtonFormField<String>(
        initialValue: _channel.id,
        isExpanded: true,
        decoration: InputDecoration(
          labelText: 'Channel',
          helperText:
              'Everyone who can see ${_channel.name} sees it. A message there '
              'says that it started.',
          helperMaxLines: 4,
        ),
        items: [
          for (final one in {
            for (final channel in _session.channelsForTournaments)
              channel.id: channel,
            // It may have gone away meanwhile, and the server says so then.
            _channel.id: _channel,
          }.values)
            DropdownMenuItem(
              value: one.id,
              child: Text(one.name, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: (id) => _choose(
          _session.channelsForTournaments
                  .where((channel) => channel.id == id)
                  .firstOrNull ??
              _channel,
        ),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Players can enter results'),
        subtitle: const Text('Only you and moderators can correct them'),
        value: _playersReport,
        onChanged: (value) => _change(() => _playersReport = value),
      ),
    ],
  );

  Widget _who() {
    final inCall = _hasTeams ? const <String>[] : _inCall;
    final call = _session.callChannel;
    final what = _hasTeams ? 'teams' : 'people';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: _isFull ? null : () => unawaited(_add()),
              icon: const Icon(Icons.add, size: 18),
              label: Text(_hasTeams ? 'Add a team' : 'Add'),
            ),
            if (call != null && inCall.isNotEmpty)
              OutlinedButton.icon(
                onPressed: _isFull ? null : _addCall,
                icon: const Icon(Icons.group_outlined, size: 18),
                label: Text('Everyone in ${call.name}'),
              ),
            if (_isBracket && _lines.length > 1)
              OutlinedButton.icon(
                onPressed: _shuffle,
                icon: const Icon(Icons.shuffle, size: 18),
                label: const Text('Shuffle'),
              ),
          ],
        ),
        Semantics(
          liveRegion: true,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Muted('$fewestEntrants to $mostEntrants'),
              Text(
                '${_lines.length} ${_lines.length == 1 ? (_hasTeams ? 'team' : 'person') : what}',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ],
          ),
        ),
        Expanded(
          child: ReorderableListView.builder(
            buildDefaultDragHandles: false,
            itemCount: _lines.length,
            onReorderItem: _move,
            itemBuilder: _line,
          ),
        ),
        if (_isBracket && _lines.length >= fewestEntrants)
          Muted(whoSkips(_lines.length)),
        if (_missing case final missing?) Muted(missing),
        if (_problem case final problem?) Problem(problem),
      ],
    );
  }

  Widget _line(BuildContext context, int at) {
    final palette = context.palette;
    final line = _lines[at];
    final entrant = line.entrant;
    final name = entrantName(entrant, _session.nameOf);
    final isOwn =
        entrant.name == null && entrant.userIds.contains(_session.account.id);
    final skips =
        _isBracket &&
        _lines.length >= fewestEntrants &&
        at < skippedBy(_lines.length);
    final note = !entrant.userIds.every(_canSee)
        ? "can't see ${_channel.name}"
        : skips
        ? 'skips a round'
        : entrant.name == null
        ? null
        : entrant.userIds.isEmpty
        ? 'guest'
        : inOneLine([for (final id in entrant.userIds) _session.nameOf(id)]);
    return Padding(
      key: ObjectKey(line),
      padding: const EdgeInsets.only(bottom: 4),
      child: CallbackShortcuts(
        bindings: {
          if (_isBracket) ...{
            const SingleActivator(LogicalKeyboardKey.arrowUp, alt: true): () =>
                _step(line, -1),
            const SingleActivator(
              LogicalKeyboardKey.arrowDown,
              alt: true,
            ): () =>
                _step(line, 1),
          },
        },
        child: Material(
          color: palette.main,
          borderRadius: palette.corners,
          child: Semantics(
            container: true,
            explicitChildNodes: true,
            customSemanticsActions: {
              if (_isBracket && at > 0)
                const CustomSemanticsAction(label: 'Move up'): () =>
                    _step(line, -1),
              if (_isBracket && at < _lines.length - 1)
                const CustomSemanticsAction(label: 'Move down'): () =>
                    _step(line, 1),
            },
            child: Row(
              children: [
                if (_isBracket)
                  ReorderableDragStartListener(
                    index: at,
                    child: MouseRegion(
                      cursor: SystemMouseCursors.grab,
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Icon(
                          Icons.drag_indicator,
                          size: 18,
                          color: palette.muted,
                        ),
                      ),
                    ),
                  )
                else
                  const SizedBox(width: 10),
                Expanded(
                  child: InkWell(
                    focusNode: line.focus,
                    onTap: _hasTeams
                        ? () => unawaited(_add(line))
                        : line.focus.requestFocus,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Row(
                        spacing: 10,
                        children: [
                          if (_isBracket)
                            SizedBox(width: 22, child: Muted('${at + 1}')),
                          EntrantPicture(entrant, name: name),
                          Expanded(
                            child: Text(
                              isOwn ? '$name (you)' : name,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 16),
                            ),
                          ),
                          if (note != null) Flexible(child: Muted(note)),
                        ],
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Take $name out',
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () => _change(() {
                    _lines.removeAt(at);
                    // The row still has it until the next frame.
                    WidgetsBinding.instance.addPostFrameCallback(
                      (_) => line.focus.dispose(),
                    );
                  }),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Adds people one after the other, and guests by any name.
class _AddPeople extends StatefulWidget {
  const _AddPeople({
    required this.session,
    required this.canSee,
    required this.isIn,
    required this.mayAdd,
    required this.onAdd,
  });

  final Session session;
  final bool Function(String userId) canSee;
  final bool Function(String userId) isIn;
  final bool Function() mayAdd;
  final void Function(Entrant entrant) onAdd;

  @override
  State<_AddPeople> createState() => _AddPeopleState();
}

class _AddPeopleState extends State<_AddPeople> {
  final _search = TextEditingController();
  final _field = FocusNode();

  @override
  void dispose() {
    _search.dispose();
    _field.dispose();
    super.dispose();
  }

  void _add(Entrant entrant) {
    widget.onAdd(entrant);
    if (!widget.mayAdd()) return Navigator.pop(context);
    setState(_search.clear);
    _field.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final typed = _search.text.trim();
    final wanted = typed.toLowerCase();
    final found = [
      for (final member in widget.session.members)
        if (!widget.isIn(member.id) &&
            widget.canSee(member.id) &&
            (member.displayName.toLowerCase().contains(wanted) ||
                member.username.contains(wanted)))
          member,
    ];
    return AlertDialog(
      title: const Text('Who plays?'),
      content: SizedBox(
        width: 420,
        height: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Semantics(
              label: 'Name',
              child: TextField(
                controller: _search,
                focusNode: _field,
                autofocus: true,
                inputFormatters: [
                  LengthLimitingTextInputFormatter(longestName),
                ],
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Name',
                  helperText: 'Someone here, or any name for a guest',
                ),
              ),
            ),
            Expanded(
              child: ListView(
                children: [
                  for (final member in found)
                    PickRow(
                      title: member.displayName,
                      detail: member.username,
                      leading: PersonPicture(
                        id: member.id,
                        name: member.displayName,
                        size: 28,
                      ),
                      onTap: () => _add(Entrant(userIds: [member.id])),
                    ),
                  if (typed.isNotEmpty)
                    PickRow(
                      title: 'Add "$typed" as a guest',
                      leading: const Icon(Icons.person_add_outlined, size: 24),
                      onTap: () => _add(Entrant(name: typed)),
                    )
                  else if (found.isEmpty)
                    const Text('Everyone who can see the channel is in it.'),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Done'),
        ),
      ],
    );
  }
}

/// Makes a team, or changes one.
class _TeamWindow extends StatefulWidget {
  const _TeamWindow({
    required this.session,
    required this.team,
    required this.people,
  });

  final Session session;
  final Entrant? team;
  final List<Member> people;

  @override
  State<_TeamWindow> createState() => _TeamWindowState();
}

class _TeamWindowState extends State<_TeamWindow> {
  late final _name = TextEditingController(text: widget.team?.name);
  late final _chosen = {...?widget.team?.userIds};

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final name = _name.text.trim();
    final isFull = _chosen.length >= mostInTeam;
    return AlertDialog(
      title: Text(widget.team == null ? 'Add a team' : 'Change the team'),
      content: SizedBox(
        width: 420,
        height: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Semantics(
              label: 'Name of the team',
              child: TextField(
                controller: _name,
                autofocus: true,
                inputFormatters: [
                  LengthLimitingTextInputFormatter(longestName),
                ],
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Name of the team',
                ),
              ),
            ),
            Muted(
              'Who is in it? ${_chosen.length} of up to $mostInTeam. You can '
              'also leave them out.',
            ),
            Expanded(
              child: Material(
                type: MaterialType.transparency,
                child: ListView(
                  children: [
                    for (final member in widget.people)
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        secondary: PersonPicture(
                          id: member.id,
                          name: member.displayName,
                          size: 28,
                        ),
                        title: Text(member.displayName),
                        value: _chosen.contains(member.id),
                        onChanged: isFull && !_chosen.contains(member.id)
                            ? null
                            : (isIn) => setState(
                                () => isIn!
                                    ? _chosen.add(member.id)
                                    : _chosen.remove(member.id),
                              ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: name.isEmpty
              ? null
              : () => Navigator.pop(
                  context,
                  Entrant(name: name, userIds: [..._chosen]),
                ),
          child: Text(widget.team == null ? 'Add' : 'Save'),
        ),
      ],
    );
  }
}
