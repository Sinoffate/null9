import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../permissions/parts.dart' show Muted, askFirst, askName;
import '../permissions/ranks.dart';
import '../profiles/person_picture.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../theme/palette.dart';
import 'call_table.dart';
import 'dice.dart';
import 'table_parts.dart';
import 'turns.dart';

/// The dice, the game master and the list of turns of the call. At the side everything is in
/// one column. On a phone there are two tabs, because the keyboard takes half of it.
class TablePanel extends StatefulWidget {
  const TablePanel({
    super.key,
    required this.session,
    required this.table,
    required this.settings,
    this.isPhone = false,
  });

  final Session session;
  final CallTable table;
  final Settings settings;
  final bool isPhone;

  @override
  State<TablePanel> createState() => _TablePanelState();
}

class _TablePanelState extends State<TablePanel> {
  /// What the buttons add. Any other dice can be typed.
  static const _dice = [4, 6, 8, 10, 12, 20];
  static const _tab = 'table.shows_turns';

  final _typed = TextEditingController();
  final _typing = FocusNode();
  String? _problem;
  bool _isRolling = false;

  /// The list as this person wants it, until the server has said that it is so.
  TurnList? _wanted;

  CallTable get _table => widget.table;
  TurnList get _turns => _wanted ?? _table.turns;
  bool get _showsTurns => widget.settings.choice<bool>(_tab) ?? false;

  @override
  void dispose() {
    _typed.dispose();
    _typing.dispose();
    super.dispose();
  }

  Future<void> _roll() async {
    final dice = _typed.text.trim();
    if (_isRolling || dice.isEmpty) return;
    setState(() {
      _isRolling = true;
      _problem = null;
    });
    String? problem;
    try {
      await _table.roll(dice);
    } on ApiException catch (error) {
      problem = error.message;
    }
    if (!mounted) return;
    setState(() {
      _isRolling = false;
      _problem = problem;
    });
  }

  void _add(int sides) => setState(() {
    _problem = null;
    _typed.text = withDie(_typed.text, sides);
    _typed.selection = TextSelection.collapsed(offset: _typed.text.length);
  });

  Future<void> _change(TurnList Function(TurnList now) change) async {
    setState(() => _wanted = change(_table.turns));
    await tryAtTable(context, () => _table.change(change));
    if (mounted) setState(() => _wanted = null);
  }

  void _setMaster({required bool on}) =>
      unawaited(tryAtTable(context, () => _table.setGameMaster(on: on)));

  Future<void> _stepDown() async {
    if (!_table.rolls.any((roll) => roll.isHidden)) {
      return _setMaster(on: false);
    }
    await askFirst(
      context,
      widget.session,
      title: 'Step down as the game master?',
      text: 'Your hidden rolls are deleted then. Nobody gets to see them.',
      action: 'Step down',
      onAction: () => _table.setGameMaster(on: false),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_table, widget.settings]),
    builder: (context, _) {
      final inset = widget.isPhone ? 16.0 : context.palette.threadInset;
      final dice = !widget.isPhone || !_showsTurns;
      final turns = !widget.isPhone || _showsTurns;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.isPhone)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: inset),
              child: _tabs(),
            ),
          Expanded(
            child: CustomScrollView(
              slivers: [
                if (turns)
                  ..._turnParts(inset)
                else if (_table.turns.current != null)
                  _box(
                    inset,
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TurnSign(
                        table: _table,
                        onOpen: () => widget.settings.setChoice(_tab, true),
                      ),
                    ),
                  ),
                if (dice) ..._rollParts(inset, hasHeading: turns),
                const SliverToBoxAdapter(child: SizedBox(height: 12)),
              ],
            ),
          ),
          if (dice || widget.isPhone && _hasTurnButtons)
            DecoratedBox(
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: context.palette.line)),
              ),
              child: Padding(
                padding: EdgeInsets.fromLTRB(inset, 12, inset, 12),
                child: dice ? _roller() : _turnButtons(),
              ),
            ),
        ],
      );
    },
  );

  Widget _box(double inset, Widget child, {double top = 12}) =>
      SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.fromLTRB(inset, top, inset, 0),
          child: child,
        ),
      );

  Widget _tabs() => Row(
    children: [
      for (final (title, isTurns) in const [('Dice', false), ('Turns', true)])
        Expanded(
          child: Semantics(
            selected: _showsTurns == isTurns,
            button: true,
            child: InkWell(
              onTap: () => widget.settings.setChoice(_tab, isTurns),
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      width: _showsTurns == isTurns ? 3 : 1,
                      color: _showsTurns == isTurns
                          ? context.palette.accent
                          : context.palette.line,
                    ),
                  ),
                ),
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: _showsTurns == isTurns ? FontWeight.bold : null,
                    color: _showsTurns == isTurns
                        ? context.palette.text
                        : context.palette.muted,
                  ),
                ),
              ),
            ),
          ),
        ),
    ],
  );

  // The game master and the turns.

  Widget _master() {
    final id = _table.gameMaster;
    final isAway = id != null && !_table.isHere(id);
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 4,
      children: [
        Text(
          id == null
              ? 'Nobody is the game master'
              : _table.isGameMaster
              ? 'You are the game master'
              : '${_table.nameOf(id)} is the game master'
                    '${isAway ? ', and not here now' : ''}',
          style: TextStyle(
            fontSize: 15,
            color: id == null ? context.palette.muted : null,
          ),
        ),
        if (_table.isConnected)
          if (id == null)
            if (_table.mayTakePart)
              OutlinedButton(
                onPressed: () => _setMaster(on: true),
                child: const Text('Be the game master'),
              )
            else
              const SizedBox.shrink()
          else if (_table.isGameMaster)
            TextButton(
              onPressed: () => unawaited(_stepDown()),
              child: const Text('Step down'),
            )
          else if (_table.mayEndGameMaster)
            Tooltip(
              message: 'End the part of ${_table.nameOf(id)}',
              child: TextButton(
                onPressed: () => _setMaster(on: false),
                child: const Text('End it'),
              ),
            ),
      ],
    );
  }

  List<Widget> _turnParts(double inset) {
    final turns = _turns;
    final isEmpty = turns.turns.isEmpty;
    final mayChange = _table.mayChangeTurns && _table.isConnected;
    final waitsFor = _table.gameMaster;
    final current = turns.current;
    return [
      _box(inset, _master()),
      _box(
        inset,
        Row(
          children: [
            Expanded(
              child: PageHeading(
                turns.round > 0 && !isEmpty
                    ? 'Turns, round ${turns.round}'
                    : 'Turns',
                size: 16,
              ),
            ),
            if (mayChange && !isEmpty) _more(),
          ],
        ),
      ),
      if (isEmpty)
        _box(
          inset,
          Muted(
            _table.mayChangeTurns
                ? 'Take turns with everyone in ${_table.channel?.name ?? 'the call'}, '
                      'or add names yourself.'
                : 'Nobody takes turns yet.',
          ),
        )
      else
        SliverPadding(
          padding: EdgeInsets.fromLTRB(inset, 6, inset, 0),
          sliver: mayChange
              ? SliverReorderableList(
                  itemCount: turns.turns.length,
                  onReorderItem: (from, to) => unawaited(
                    _change((now) => now.moved(turns.turns[from].id, to: to)),
                  ),
                  itemBuilder: (context, at) =>
                      _row(turns, at, mayChange: true),
                )
              : SliverList.builder(
                  itemCount: turns.turns.length,
                  itemBuilder: (context, at) =>
                      _row(turns, at, mayChange: false),
                ),
        ),
      if (_hasTurnButtons && !widget.isPhone) _box(inset, _turnButtons()),
      if (waitsFor != null &&
          !_table.isHere(waitsFor) &&
          current?.userId != null &&
          !_table.isMyTurn)
        _box(inset, Muted('${nameOfTurn(_table, current!)} can press "Done".')),
    ];
  }

  Widget _row(TurnList turns, int at, {required bool mayChange}) {
    final palette = context.palette;
    final turn = turns.turns[at];
    final id = turn.userId;
    final isNow = turn.id == turns.currentId;
    final isAway = id != null && !_table.isHere(id);
    final name = nameOfTurn(_table, turn);
    void move(int to) {
      if (to < 0 || to >= turns.turns.length) return;
      unawaited(_change((now) => now.moved(turn.id, to: to)));
    }

    final row = Container(
      constraints: BoxConstraints(minHeight: widget.isPhone ? 48 : 34),
      decoration: BoxDecoration(
        color: isNow ? palette.panel : null,
        borderRadius: palette.corners,
        border: Border(
          left: BorderSide(
            width: 3,
            color: isNow ? palette.accent : Colors.transparent,
          ),
        ),
      ),
      padding: const EdgeInsets.only(left: 6, right: 4),
      child: Row(
        children: [
          if (mayChange)
            ReorderableDragStartListener(
              index: at,
              child: MouseRegion(
                cursor: SystemMouseCursors.grab,
                child: SizedBox(
                  width: widget.isPhone ? 40 : 26,
                  height: widget.isPhone ? 48 : 34,
                  child: Icon(
                    Icons.drag_indicator,
                    size: 18,
                    color: palette.muted,
                  ),
                ),
              ),
            ),
          Expanded(
            child: Opacity(
              opacity: isAway ? 0.6 : 1,
              child: Row(
                spacing: 9,
                children: [
                  if (id != null)
                    PersonPicture(id: id, name: name, size: 24)
                  else
                    NamePicture(name),
                  Expanded(
                    child: Text(
                      _table.isMe(id) ? '$name (you)' : name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      semanticsLabel: isAway ? '$name, not in the call' : null,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: isNow ? FontWeight.bold : null,
                        color: id == null
                            ? null
                            : palette.roleOnMain(
                                widget.session.colourRoleOf(id)?.color,
                              ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (isNow)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                'Now',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: palette.warning,
                ),
              ),
            ),
          if (mayChange)
            IconButton(
              tooltip: 'Take $name out',
              style: widget.isPhone ? null : flatIconButton,
              onPressed: () =>
                  unawaited(_change((now) => now.without(turn.id))),
              icon: const Icon(Icons.close, size: 18),
            ),
        ],
      ),
    );
    if (!mayChange) return KeyedSubtree(key: ValueKey(turn.id), child: row);
    return CallbackShortcuts(
      key: ValueKey(turn.id),
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowUp, alt: true): () =>
            move(at - 1),
        const SingleActivator(LogicalKeyboardKey.arrowDown, alt: true): () =>
            move(at + 1),
      },
      child: Focus(
        child: Builder(
          builder: (context) => Semantics(
            container: true,
            customSemanticsActions: {
              if (at > 0)
                const CustomSemanticsAction(label: 'Move up'): () =>
                    move(at - 1),
              if (at < turns.turns.length - 1)
                const CustomSemanticsAction(label: 'Move down'): () =>
                    move(at + 1),
            },
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                borderRadius: palette.corners,
                border: Focus.of(context).hasPrimaryFocus
                    ? Border.all(color: palette.accent, width: 2)
                    : null,
              ),
              // While it is dragged, nothing else gives it a surface.
              child: Material(type: MaterialType.transparency, child: row),
            ),
          ),
        ),
      ),
    );
  }

  Widget _more() => MenuAnchor(
    menuChildren: [
      MenuItemButton(
        leadingIcon: const Icon(Icons.undo),
        onPressed: _turns.mayGoBack
            ? () => unawaited(_change((now) => now.back()))
            : null,
        child: const Text('Go back one'),
      ),
      MenuItemButton(
        leadingIcon: const Icon(Icons.replay),
        onPressed: () => unawaited(_change((now) => now.restarted())),
        child: const Text('Start again at round 1'),
      ),
      MenuItemButton(
        leadingIcon: const Icon(Icons.delete_outline),
        onPressed: () => unawaited(
          askFirst(
            context,
            widget.session,
            title: 'Clear the list of turns?',
            text: 'Everyone in the call loses it, with the round.',
            action: 'Clear the list',
            onAction: () =>
                _table.change((now) => TurnList(revision: now.revision)),
          ),
        ),
        child: const Text('Clear the list…'),
      ),
    ],
    builder: (context, menu, _) => IconButton(
      tooltip: 'More for turns',
      onPressed: () => menu.isOpen ? menu.close() : menu.open(),
      icon: const Icon(Icons.more_horiz),
    ),
  );

  bool get _hasTurnButtons =>
      _table.isConnected &&
      // On a phone, "Done" stands right below, in the panel of the call.
      (_table.mayChangeTurns || _table.mayGoOn && !widget.isPhone);

  Widget _turnButtons() {
    final isEmpty = _turns.turns.isEmpty;
    final mayChange = _table.mayChangeTurns;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        if (isEmpty)
          FilledButton.icon(
            onPressed: () =>
                unawaited(_change((now) => now.withPeople(_table.people))),
            icon: const Icon(Icons.group_outlined, size: 18),
            label: const Text('Everyone here'),
          )
        else if (_table.isMyTurn)
          FilledButton.icon(
            onPressed: () => unawaited(tryAtTable(context, _table.next)),
            icon: const Icon(Icons.check, size: 18),
            label: const Text('Done'),
          )
        else
          FilledButton.icon(
            onPressed: () => unawaited(tryAtTable(context, _table.next)),
            icon: const Icon(Icons.arrow_forward, size: 18),
            label: const Text('Next'),
          ),
        if (mayChange) _addButton(),
        if (mayChange && _turns.turns.length > 1)
          OutlinedButton.icon(
            onPressed: () => unawaited(_shuffle()),
            icon: const Icon(Icons.shuffle, size: 18),
            label: const Text('Shuffle'),
          ),
      ],
    );
  }

  /// Worked out once, so that the list doesn't jump to another order when the server answers.
  Future<void> _shuffle() {
    final shuffled = _table.turns.shuffled();
    return _change((_) => shuffled);
  }

  Widget _addButton() {
    final there = {for (final turn in _turns.turns) turn.userId};
    return MenuAnchor(
      menuChildren: [
        for (final MapEntry(key: id, value: name) in _table.people.entries)
          if (!there.contains(id))
            MenuItemButton(
              leadingIcon: PersonPicture(id: id, name: name, size: 22),
              onPressed: () =>
                  unawaited(_change((now) => now.withPeople({id: name}))),
              child: Text(name),
            ),
        MenuItemButton(
          leadingIcon: const Icon(Icons.edit_outlined),
          onPressed: () => unawaited(
            askName(
              context,
              widget.session,
              title: 'Add to the turns',
              label: 'Name',
              action: 'Add',
              onName: (name) => _table.change((now) => now.withName(name)),
            ),
          ),
          child: const Text('Someone else…'),
        ),
      ],
      builder: (context, menu, _) => OutlinedButton.icon(
        onPressed: _turns.isFull
            ? null
            : () => menu.isOpen ? menu.close() : menu.open(),
        icon: const Icon(Icons.add, size: 18),
        label: const Text('Add'),
      ),
    );
  }

  // The dice.

  List<Widget> _rollParts(double inset, {required bool hasHeading}) {
    final rolls = _table.rolls.toList();
    return [
      if (hasHeading)
        _box(inset, const PageHeading('Rolls', size: 16), top: 18),
      if (rolls.isEmpty)
        _box(
          inset,
          Muted(
            _table.isLoaded
                ? 'Nobody has rolled yet. Everyone in '
                      '${_table.channel?.name ?? 'the call'} sees what falls.'
                : 'Loading…',
          ),
        )
      else
        SliverPadding(
          padding: EdgeInsets.fromLTRB(inset, 10, inset, 0),
          sliver: SliverList.separated(
            itemCount: rolls.length,
            separatorBuilder: (_, _) => const SizedBox(height: 6),
            itemBuilder: (context, at) => PersonRoll(
              key: ValueKey(rolls[at].id),
              session: widget.session,
              table: _table,
              roll: rolls[at],
            ),
          ),
        ),
    ];
  }

  Widget _roller() {
    final palette = context.palette;
    if (!_table.isConnected) {
      return _notNow(
        Icons.sync,
        'Reconnecting. You can roll again in a moment.',
      );
    }
    if (!_table.mayTakePart) {
      return _notNow(
        Icons.visibility_off_outlined,
        'You can watch, but not roll here.',
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        if (_table.isGameMaster)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: !widget.isPhone,
            title: const Text('Only I see it', style: TextStyle(fontSize: 16)),
            value: _table.hidesRolls,
            onChanged: (hides) => _table.hidesRolls = hides,
          ),
        Row(
          spacing: 6,
          children: [
            for (final sides in _dice)
              Expanded(
                child: Semantics(
                  label: 'Add a die with $sides sides',
                  child: TextButton(
                    style: TextButton.styleFrom(
                      backgroundColor: palette.panel,
                      foregroundColor: palette.text,
                      padding: EdgeInsets.zero,
                      minimumSize: Size(0, widget.isPhone ? 48 : 36),
                    ),
                    onPressed: () => _add(sides),
                    child: FittedBox(
                      child: ExcludeSemantics(child: Text('d$sides')),
                    ),
                  ),
                ),
              ),
          ],
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            Expanded(
              child: Semantics(
                label: 'Dice',
                child: TextField(
                  controller: _typed,
                  focusNode: _typing,
                  autocorrect: false,
                  enableSuggestions: false,
                  textInputAction: TextInputAction.done,
                  // The keyboard stays, for the next roll.
                  onEditingComplete: () {},
                  onSubmitted: (_) => unawaited(_roll()),
                  onChanged: (_) => setState(() => _problem = null),
                  decoration: InputDecoration(
                    hintText: '2d6+3',
                    errorText: _problem,
                    errorMaxLines: 4,
                  ),
                ),
              ),
            ),
            SizedBox(
              height: 48,
              child: FilledButton.icon(
                onPressed: _isRolling || _typed.text.trim().isEmpty
                    ? null
                    : () => unawaited(_roll()),
                icon: const Icon(diceIcon, size: 18),
                label: const Text('Roll'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _notNow(IconData icon, String text) => Semantics(
    liveRegion: true,
    child: Row(
      spacing: 8,
      children: [
        Icon(icon, size: 18, color: context.palette.muted),
        Expanded(child: Muted(text)),
      ],
    ),
  );
}
