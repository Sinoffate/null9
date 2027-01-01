import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../permissions/parts.dart';
import '../profiles/person_picture.dart';
import '../screens/parts.dart';
import '../state/settings.dart';
import '../theme/palette.dart';
import '../tournaments/tournament_parts.dart' show Choices, tournamentIcon;
import 'names.dart';
import 'order.dart';
import 'order_window.dart';
import 'pick_ban_words.dart';
import 'saved_names.dart';
import 'teams.dart';

/// Two teams that another part of the app knows, such as those of a match.
typedef TeamsFrom = Future<(List<String>, List<String>)?> Function(
  BuildContext context,
);

/// Who can play now.
typedef PickBanPeople = ({
  /// Changes when someone joins or leaves the call.
  Listenable changes,

  /// Everyone in the call who has an account, by their ids.
  List<String> Function() here,
  String Function(String id) nameOf,
});

/// What the server needs to start it.
class NewPickBan {
  const NewPickBan({
    required this.names,
    required this.teams,
    required this.order,
    required this.stepSeconds,
  });

  final List<String> names;
  final PickBanTeams teams;
  final PlayOrder order;
  final int stepSeconds;

  Map<String, Object?> toJson() => {
    'names': names,
    'teams': teams.toJson(),
    'order': order.toJson(),
    'has_last': order.hasLast,
    'step_seconds': stepSeconds,
  };
}

/// Asks for the teams, the names and the order, and has [start] start it. That answers with
/// what went wrong, if anything did. True once it is started.
Future<bool> setUpPickBan(
  BuildContext context, {
  required PickBanPeople people,
  required Settings settings,
  required Future<String?> Function(NewPickBan plan) start,
  TeamsFrom? fromSplitter,
  TeamsFrom? fromMatch,
  Random? random,
}) async =>
    await showDialog<bool>(
      context: context,
      // A click beside it must not throw the names away.
      barrierDismissible: false,
      builder: (_) => _SetupWindow(
        people: people,
        settings: settings,
        start: start,
        fromSplitter: fromSplitter,
        fromMatch: fromMatch,
        random: random ?? Random(),
      ),
    ) ??
    false;

/// The names that were played last without a title of their own.
const _unnamedId = 'last';
const _lastListKey = 'pick_ban.list';
const _stepTimes = {
  15: '15 seconds',
  30: '30 seconds',
  45: '45 seconds',
  60: '1 minute',
  90: '90 seconds',
  120: '2 minutes',
};

class _SetupWindow extends StatefulWidget {
  const _SetupWindow({
    required this.people,
    required this.settings,
    required this.start,
    required this.fromSplitter,
    required this.fromMatch,
    required this.random,
  });

  final PickBanPeople people;
  final Settings settings;
  final Future<String?> Function(NewPickBan plan) start;
  final TeamsFrom? fromSplitter;
  final TeamsFrom? fromMatch;
  final Random random;

  @override
  State<_SetupWindow> createState() => _SetupWindowState();
}

class _SetupWindowState extends State<_SetupWindow> {
  final _text = TextEditingController();
  final _teams = PickBanTeams();
  List<String> _names = const [];

  /// The id of the saved list that is open.
  String? _listId;
  int _maps = 3;

  /// Null while it is the ready one for [_maps].
  PlayOrder? _changedOrder;
  int _stepSeconds = 30;
  bool _isBusy = false;
  String? _problem;

  PlayOrder get _order =>
      _changedOrder ?? PlayOrder.ready(_maps, names: _names.length);

  String _nameOf(String id) => widget.people.nameOf(id);

  @override
  void initState() {
    super.initState();
    _teams.shuffle(widget.people.here(), widget.random);
    widget.people.changes.addListener(_onPeople);
    final last = widget.settings.choice<String>(_lastListKey);
    final list = widget.settings.savedNames
        .where((list) => list.id == last)
        .firstOrNull;
    if (list != null) _open(list);
  }

  @override
  void dispose() {
    widget.people.changes.removeListener(_onPeople);
    _text.dispose();
    super.dispose();
  }

  void _onPeople() =>
      setState(() => _teams.keepOnly({...widget.people.here()}));

  void _change(VoidCallback change) => setState(() {
    change();
    _problem = null;
  });

  void _open(SavedNames? list) {
    _listId = list?.id;
    _names = list?.names ?? const [];
    _text.text = _names.join('\n');
  }

  Future<void> _take(TeamsFrom from) async {
    final teams = await from(context);
    if (teams == null || !mounted) return;
    final here = {...widget.people.here()};
    _change(() {
      _teams
        ..set(teams.$1, teams.$2)
        ..keepOnly(here);
    });
  }

  Future<void> _changeOrder() async {
    final order = await changeOrder(context, _order, names: _names.length);
    if (order != null && mounted) _change(() => _changedOrder = order);
  }

  Future<void> _saveAs() async {
    final title = await showDialog<String>(
      context: context,
      builder: (_) => const _TitleWindow(),
    );
    if (title == null || !mounted) return;
    final same = widget.settings.savedNames
        .where((list) => list.title.toLowerCase() == title.toLowerCase())
        .firstOrNull;
    final id = same?.id ?? '${DateTime.now().microsecondsSinceEpoch}';
    widget.settings.saveNames(SavedNames(id: id, title: title, names: _names));
    _change(() => _listId = id);
  }

  void _delete(SavedNames list) => _change(() {
    widget.settings.deleteNames(list.id);
    // What is in the field stays, so this alone loses no names that are about to be played.
    _listId = null;
  });

  void _keepNames() {
    final list = widget.settings.savedNames
        .where((list) => list.id == _listId)
        .firstOrNull;
    final id = list?.id ?? _unnamedId;
    widget.settings
      ..saveNames(
        SavedNames(id: id, title: list?.title ?? 'Last list', names: _names),
      )
      ..setChoice(_lastListKey, id);
  }

  Future<void> _start() async {
    _change(() => _isBusy = true);
    _keepNames();
    final problem = await widget.start(
      NewPickBan(
        names: _names,
        teams: _teams,
        order: _order,
        stepSeconds: _stepSeconds,
      ),
    );
    if (!mounted) return;
    if (problem == null) return Navigator.pop(context, true);
    setState(() {
      _isBusy = false;
      _problem = problem;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isNarrow =
        MediaQuery.sizeOf(context).width < 860 || hasLargeText(context);
    final canStart =
        !_isBusy &&
        _teams.isComplete &&
        problemWithNames(_names) == null &&
        _order.problemWith(_names.length) == null;
    final window = AlertDialog(
      title: const Text('Pick and ban'),
      content: SizedBox(
        width: isNarrow ? 460 : 750,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [
              _pair(isNarrow, _team(0), _team(1), spacing: 12),
              _sources(),
              if (_watching case final watching when watching.isNotEmpty)
                _people('Only watching', watching),
              _pair(isNarrow, _namesField(), _choices(), spacing: 26),
              if (_problem case final problem?) Problem(problem),
            ],
          ),
        ),
      ),
      actionsAlignment: MainAxisAlignment.spaceBetween,
      actionsOverflowButtonSpacing: 8,
      actions: [
        const Muted('The list is saved on this device.'),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            OutlinedButton(
              onPressed: _isBusy ? null : () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              onPressed: canStart ? _start : null,
              icon: const Icon(Icons.toll_outlined, size: 18),
              label: const Text('Toss the coin'),
            ),
          ],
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
  }

  /// Beside each other, or below each other with little room.
  Widget _pair(
    bool isNarrow,
    Widget first,
    Widget second, {
    required double spacing,
  }) => isNarrow
      ? Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: spacing,
          children: [first, second],
        )
      : Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: spacing,
          children: [
            Expanded(child: first),
            Expanded(child: second),
          ],
        );

  List<String> get _watching => [
    for (final id in widget.people.here())
      if (_teams.teamOf(id) == null) id,
  ];

  Widget _team(int team) {
    final decides = _teams.decides(team);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: context.palette.main,
        borderRadius: context.palette.corners,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          _people(teamName(team), _teams.of(team)),
          if (decides == null)
            const Muted('Nobody is in this team.')
          else
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Muted('${_nameOf(decides)} decides.'),
                if (_teams.of(team).length > 1)
                  MenuAnchor(
                    menuChildren: [
                      for (final id in _teams.of(team))
                        MenuItemButton(
                          onPressed: () => _change(() => _teams.decide(id)),
                          child: Text('${_nameOf(id)} decides'),
                        ),
                    ],
                    builder: (context, menu, _) => TextButton(
                      onPressed: () => menu.isOpen ? menu.close() : menu.open(),
                      child: Text(
                        'Change',
                        semanticsLabel:
                            'Change who decides for '
                            '${teamName(team)}',
                        style: const TextStyle(
                          decoration: TextDecoration.underline,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _people(String title, List<String> people) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
      ),
      Wrap(children: [for (final id in people) _person(id)]),
    ],
  );

  /// Someone who can be moved.
  Widget _person(String id) {
    final name = _nameOf(id);
    final now = _teams.teamOf(id);
    return MenuAnchor(
      key: ValueKey(id),
      menuChildren: [
        for (final team in const [0, 1])
          if (team != now)
            MenuItemButton(
              onPressed: () => _change(() => _teams.put(id, team)),
              child: Text('Move to ${teamName(team)}'),
            ),
        if (now != null)
          MenuItemButton(
            onPressed: () => _change(() => _teams.put(id, null)),
            child: const Text('Only watch'),
          ),
      ],
      builder: (context, menu, _) => Tooltip(
        message: 'Move $name',
        child: TextButton.icon(
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 6),
          ),
          onPressed: () => menu.isOpen ? menu.close() : menu.open(),
          icon: ExcludeSemantics(
            child: PersonPicture(
              id: id,
              name: name,
              size: 24,
              takesFocus: false,
            ),
          ),
          label: Text(name, overflow: TextOverflow.ellipsis),
        ),
      ),
    );
  }

  Widget _sources() {
    final fromSplitter = widget.fromSplitter;
    final fromMatch = widget.fromMatch;
    return Wrap(
      spacing: 10,
      runSpacing: 8,
      children: [
        if (fromSplitter != null)
          OutlinedButton.icon(
            onPressed: () => unawaited(_take(fromSplitter)),
            icon: const Icon(Icons.group_outlined, size: 18),
            label: const Text('From the team splitter'),
          ),
        if (fromMatch != null)
          OutlinedButton.icon(
            onPressed: () => unawaited(_take(fromMatch)),
            icon: const Icon(tournamentIcon, size: 18),
            label: const Text('From a tournament match'),
          ),
        OutlinedButton.icon(
          onPressed: () => _change(
            () => _teams.shuffle(widget.people.here(), widget.random),
          ),
          icon: const Icon(Icons.shuffle, size: 18),
          label: const Text('Shuffle'),
        ),
      ],
    );
  }

  Widget _namesField() {
    const label = 'Maps or characters, one on each line';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        Row(
          spacing: 8,
          children: [
            const Expanded(child: ExcludeSemantics(child: Text(label))),
            Muted('${_names.length} of $mostNames'),
          ],
        ),
        Semantics(
          label: label,
          child: TextField(
            controller: _text,
            minLines: 7,
            maxLines: 9,
            onChanged: (text) => _change(() => _names = namesIn(text)),
          ),
        ),
        if (problemWithNames(_names) case final problem?) Problem(problem),
      ],
    );
  }

  Widget _choices() {
    final problem = _order.problemWith(_names.length);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        _savedLists(),
        Choices<int?>(
          label: 'Play',
          all: {for (final maps in readyMaps) maps: mapsInWords(maps)},
          chosen: _changedOrder == null ? _maps : null,
          onChosen: (maps) => _change(() {
            _maps = maps!;
            _changedOrder = null;
          }),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Muted('Order'),
            Text(_order.inWords, style: const TextStyle(fontSize: 15)),
            TextButton(
              style: TextButton.styleFrom(padding: EdgeInsets.zero),
              onPressed: () => unawaited(_changeOrder()),
              child: const Text(
                'Change the order',
                style: TextStyle(decoration: TextDecoration.underline),
              ),
            ),
            if (problem != null) ...[
              // Nobody did anything wrong before the first name.
              if (_names.isNotEmpty) Problem(problem.what),
              Muted(problem.help),
            ],
          ],
        ),
        DropdownButtonFormField<int>(
          initialValue: _stepSeconds,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Time for each step'),
          items: [
            for (final MapEntry(key: seconds, value: text)
                in _stepTimes.entries)
              DropdownMenuItem(value: seconds, child: Text(text)),
          ],
          onChanged: (seconds) => _change(() => _stepSeconds = seconds!),
        ),
      ],
    );
  }

  Widget _savedLists() {
    final lists = widget.settings.savedNames;
    final open = lists.where((list) => list.id == _listId).firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        const ExcludeSemantics(child: Text('A saved list')),
        MenuAnchor(
          menuChildren: [
            for (final list in lists)
              MenuItemButton(
                onPressed: () => _change(() => _open(list)),
                child: Text(list.title),
              ),
            if (lists.isNotEmpty) const Divider(height: 9),
            MenuItemButton(
              leadingIcon: const Icon(Icons.add),
              onPressed: () => _change(() => _open(null)),
              child: const Text('New list'),
            ),
            MenuItemButton(
              leadingIcon: const Icon(Icons.save_outlined),
              onPressed: _names.isEmpty ? null : () => unawaited(_saveAs()),
              child: const Text('Save with a title…'),
            ),
            if (open != null)
              MenuItemButton(
                leadingIcon: const Icon(Icons.delete_outline),
                onPressed: () => _delete(open),
                child: Text('Delete “${open.title}”'),
              ),
          ],
          builder: (context, menu, _) => Semantics(
            label: 'A saved list',
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                textStyle: Theme.of(context).textTheme.bodyLarge,
              ),
              onPressed: () => menu.isOpen ? menu.close() : menu.open(),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      open?.title ?? 'New list',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const Icon(Icons.expand_more),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Asks what a list should be called.
class _TitleWindow extends StatefulWidget {
  const _TitleWindow();

  @override
  State<_TitleWindow> createState() => _TitleWindowState();
}

class _TitleWindowState extends State<_TitleWindow> {
  static const _longest = 60;
  String _title = '';

  void _save() {
    if (_title.isNotEmpty) Navigator.pop(context, _title);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Save the list'),
    content: TextField(
      autofocus: true,
      maxLength: _longest,
      decoration: const InputDecoration(
        labelText: 'Title',
        hintText: 'Our seven maps',
      ),
      onChanged: (text) => setState(() => _title = text.trim()),
      onSubmitted: (_) => _save(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _title.isEmpty ? null : _save,
        child: const Text('Save'),
      ),
    ],
  );
}
