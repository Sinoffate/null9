import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter/semantics.dart';
import 'package:global_keys/global_keys.dart';
import 'package:material_ui/material_ui.dart';

import '../hotkeys/hotkey_choices.dart';
import '../hotkeys/hotkey_settings.dart';
import '../hotkeys/hotkeys.dart';
import '../permissions/parts.dart' show Muted;
import '../random_id.dart';
import '../screens/call_places.dart';
import '../screens/parts.dart';
import '../state/settings.dart';
import '../theme/palette.dart';
import '../theme/reading.dart';
import 'open_run.dart';
import 'run.dart';
import 'run_questions.dart';
import 'run_text.dart';
import 'run_timer.dart';
import 'saved_runs.dart';

/// Has the person choose a run or make one, and opens its timer.
Future<void> showRunSetup(BuildContext context) {
  final places = CallPlaces.of(context);
  return showCallWindow(
    context,
    RunSetup(
      open: places.openRun!,
      settings: places.settings,
      hotkeys: places.hotkeys,
    ),
    // A click beside it must not throw the splits away.
    closesBeside: false,
  );
}

class RunSetup extends StatefulWidget {
  const RunSetup({
    super.key,
    required this.open,
    required this.settings,
    required this.hotkeys,
  });

  final OpenRun open;
  final Settings settings;

  /// Null where the system has none, as on a phone.
  final Hotkeys? hotkeys;

  @override
  State<RunSetup> createState() => _RunSetupState();
}

/// One split as someone types it.
class _Field {
  _Field([String name = '']) : text = TextEditingController(text: name);

  final TextEditingController text;
  final focus = FocusNode();

  void dispose() {
    text.dispose();
    focus.dispose();
  }
}

class _RunSetupState extends State<RunSetup> {
  static const _longestName = 60;

  final _name = TextEditingController();
  final _nameFocus = FocusNode();

  /// In the order of the splits of [_run].
  List<_Field> _fields = [];

  /// What was changed of other runs in this window, by their ids.
  final _changed = <String, Run>{};
  late Run _run;
  bool _isNaming = false;

  /// Whether moving a split made best times count no more.
  bool _hasLostTimes = false;

  Settings get _settings => widget.settings;
  bool get _isSaved => _settings.runs.any((run) => run.id == _run.id);

  @override
  void initState() {
    super.initState();
    final saved = _settings.runs;
    final openId = widget.open.timer?.run.id;
    _show(
      saved.where((run) => run.id == openId).firstOrNull ??
          _settings.lastRun ??
          saved.firstOrNull,
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _nameFocus.dispose();
    for (final field in _fields) {
      field.dispose();
    }
    super.dispose();
  }

  /// Shows [run], or a new one.
  void _show(Run? run) {
    _run = run ?? Run(id: randomId(), name: '');
    _name.text = _run.name;
    _isNaming = run == null;
    _hasLostTimes = false;
    _drop(_fields);
    _fields = [for (final split in _run.splits) _Field(split)];
  }

  void _pick(Run? run) => setState(() {
    _changed[_run.id] = _run;
    _show(run == null ? null : _changed[run.id] ?? run);
  });

  /// Their text fields still use them until the next frame.
  void _drop(List<_Field> fields) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        for (final field in fields) {
          field.dispose();
        }
      });

  void _rename() {
    setState(() => _isNaming = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _nameFocus.requestFocus();
    });
  }

  Future<void> _delete() async {
    final run = _run;
    final isSure = await askAboutRun(
      context,
      title: 'Delete ${run.name}?',
      text:
          "Its splits and your best time are only on this device, so they can't "
          'come back.',
      keep: 'Keep it',
      action: 'Delete',
    );
    if (!isSure) return;
    // Its timer would save it again.
    if (widget.open.timer?.run.id == run.id) widget.open.close();
    _settings.deleteRun(run.id);
    if (!mounted) return;
    setState(() {
      final next = _settings.runs.firstOrNull;
      _show(_changed[next?.id] ?? next);
      _changed.remove(run.id);
    });
  }

  void _add() {
    final field = _Field();
    setState(() {
      _run = _run.addSplit('');
      _fields.add(field);
    });
    field.focus.requestFocus();
  }

  void _remove(_Field field) {
    setState(() {
      _run = _run.removeSplit(_fields.indexOf(field));
      _fields.remove(field);
    });
    _drop([field]);
  }

  /// Goes to the split after this one, and makes one if there is none.
  void _next(int at) {
    if (at + 1 < _fields.length) {
      _fields[at + 1].focus.requestFocus();
    } else if (_run.canAddSplit && _fields[at].text.text.trim().isNotEmpty) {
      _add();
    }
  }

  void _move(int from, int to) {
    if (to < 0 || to >= _fields.length || from == to) return;
    int times(Run run) => run.bests.nonNulls.length;
    setState(() {
      final moved = _run.moveSplit(from, to);
      if (times(moved) < times(_run)) _hasLostTimes = true;
      _run = moved;
      _fields.insert(to, _fields.removeAt(from));
    });
  }

  void _step(_Field field, int by) {
    final from = _fields.indexOf(field);
    _move(from, from + by);
    // Moving the field can take the focus away.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) field.focus.requestFocus();
    });
  }

  /// [run] without the spaces around names, and without the splits that have none.
  static Run _tidy(Run run) {
    var tidy = run.rename(run.name.trim());
    for (var at = run.splits.length - 1; at >= 0; at--) {
      final split = run.splits[at].trim();
      tidy = split.isEmpty ? tidy.removeSplit(at) : tidy.renameSplit(at, split);
    }
    return tidy;
  }

  void _open() {
    final saved = {for (final run in _settings.runs) run.id: run};
    final chosen = _tidy(_run);
    for (final run in [..._changed.values.map(_tidy), chosen]) {
      if (run.name.isNotEmpty && run != saved[run.id]) _settings.saveRun(run);
    }
    _settings.rememberRun(chosen.id);
    widget.open.open(chosen);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.open, widget.open.timer]),
    builder: (context, _) {
      final isNarrow =
          MediaQuery.sizeOf(context).width < 900 || hasLargeText(context);
      final hotkeys = widget.hotkeys;
      final hasStarted = widget.open.timer?.phase == RunPhase.running;
      return CallWindow(
        title: 'Run timer',
        width: isNarrow || hotkeys == null ? 480 : 810,
        close: 'Cancel',
        actions: [
          FilledButton(
            onPressed: _run.name.trim().isEmpty || hasStarted ? null : _open,
            child: const Text('Open the timer'),
          ),
        ],
        children: [
          if (hotkeys == null)
            _splits()
          else if (isNarrow) ...[
            _splits(),
            _keys(hotkeys),
          ] else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 28,
              children: [
                Expanded(child: _splits()),
                SizedBox(width: 320, child: _keys(hotkeys)),
              ],
            ),
          const Muted(
            'Your runs, splits and best times stay on this device. Only you see '
            'the timer.',
            size: 15,
          ),
          if (hasStarted)
            const Problem(
              'Your run has started. Stop it before you change it.',
            ),
        ],
      );
    },
  );

  Widget _splits() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 14,
    children: [
      if (_settings.runs.isNotEmpty) _picker(),
      if (_isNaming)
        Semantics(
          label: 'Name of the run',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 6,
            children: [
              const ExcludeSemantics(
                child: Text('Name of the run', style: TextStyle(fontSize: 15)),
              ),
              TextField(
                controller: _name,
                focusNode: _nameFocus,
                autofocus: true,
                inputFormatters: noLongerThan(_longestName),
                onChanged: (name) => setState(() => _run = _run.rename(name)),
              ),
            ],
          ),
        ),
      if (_fields.isEmpty)
        const Muted(
          'Add a few splits, or none at all. Then it is a plain stopwatch.',
          size: 15,
        )
      else
        _list(),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: OutlinedButton.icon(
          onPressed: _run.canAddSplit ? _add : null,
          icon: const Icon(Icons.add, size: 18),
          label: const Text('Add a split'),
        ),
      ),
      if (_hasLostTimes)
        Semantics(
          liveRegion: true,
          child: const Muted(
            'Some best times are gone, because they belonged to the old order. '
            '"Cancel" brings them back.',
          ),
        ),
    ],
  );

  Widget _picker() {
    final isSaved = _isSaved;
    final title = isSaved ? _run.name : 'New run';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        const ExcludeSemantics(
          child: Text('Run', style: TextStyle(fontSize: 15)),
        ),
        MenuAnchor(
          menuChildren: [
            for (final run in _settings.runs)
              MenuItemButton(
                onPressed: () => _pick(run),
                child: Text(
                  run.id == _run.id
                      ? _run.name
                      : _changed[run.id]?.name ?? run.name,
                ),
              ),
            const Divider(height: 9),
            MenuItemButton(
              leadingIcon: const Icon(Icons.add),
              onPressed: isSaved ? () => _pick(null) : null,
              child: const Text('New run'),
            ),
            if (isSaved) ...[
              MenuItemButton(
                leadingIcon: const Icon(Icons.edit_outlined),
                onPressed: _rename,
                child: const Text('Rename it'),
              ),
              MenuItemButton(
                leadingIcon: const Icon(Icons.delete_outline),
                onPressed: () => unawaited(_delete()),
                child: const Text('Delete it…'),
              ),
            ],
          ],
          builder: (context, menu, _) => Semantics(
            label: 'Run',
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                textStyle: Theme.of(context).textTheme.bodyLarge,
              ),
              onPressed: () => menu.isOpen ? menu.close() : menu.open(),
              child: Row(
                children: [
                  Expanded(child: Text(title, overflow: TextOverflow.ellipsis)),
                  const Icon(Icons.expand_more),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// How much height a split takes. The window wants to know it in advance.
  double _height(BuildContext context) {
    final field = max(40, ReadingScope.room(context, 16) * 1.4 + 20);
    return field +
        (hasLargeText(context) ? ReadingScope.room(context, 12) * 1.5 + 8 : 0) +
        6;
  }

  Widget _list() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 8,
    children: [
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        spacing: 12,
        children: [
          const Text('Splits, in their order', style: TextStyle(fontSize: 14)),
          if (_run.best != null && !hasLargeText(context))
            const Muted('Your best'),
        ],
      ),
      SizedBox(
        height: _height(context) * _fields.length,
        child: ReorderableListView.builder(
          primary: false,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          itemExtent: _height(context),
          itemCount: _fields.length,
          onReorderItem: _move,
          itemBuilder: _split,
        ),
      ),
    ],
  );

  Widget _split(BuildContext context, int at) {
    final field = _fields[at];
    final best = _run.bests[at];
    final isLarge = hasLargeText(context);
    final name = _run.splits[at].trim();
    return Padding(
      key: ObjectKey(field),
      padding: const EdgeInsets.only(bottom: 6),
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowUp, alt: true): () =>
              _step(field, -1),
          const SingleActivator(LogicalKeyboardKey.arrowDown, alt: true): () =>
              _step(field, 1),
        },
        child: Material(
          type: MaterialType.transparency,
          child: Row(
            children: [
              ReorderableDragStartListener(
                index: at,
                child: MouseRegion(
                  cursor: SystemMouseCursors.grab,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(0, 10, 8, 10),
                    child: Icon(
                      Icons.drag_indicator,
                      size: 18,
                      color: context.palette.muted,
                    ),
                  ),
                ),
              ),
              Expanded(
                child: Semantics(
                  label: 'Split ${at + 1}',
                  customSemanticsActions: {
                    if (at > 0)
                      const CustomSemanticsAction(label: 'Move up'): () =>
                          _step(field, -1),
                    if (at < _fields.length - 1)
                      const CustomSemanticsAction(label: 'Move down'): () =>
                          _step(field, 1),
                  },
                  child: TextField(
                    controller: field.text,
                    focusNode: field.focus,
                    inputFormatters: noLongerThan(_longestName),
                    textCapitalization: TextCapitalization.sentences,
                    textInputAction: TextInputAction.next,
                    // Otherwise the field would also move the focus on by itself.
                    onEditingComplete: () {},
                    onSubmitted: (_) => _next(_fields.indexOf(field)),
                    onChanged: (name) =>
                        setState(() => _run = _run.renameSplit(at, name)),
                    decoration: InputDecoration(
                      isDense: true,
                      helperText: isLarge && best != null
                          ? 'Best ${runTime(best)}'
                          : null,
                    ),
                  ),
                ),
              ),
              if (_run.best != null && !isLarge)
                SizedBox(
                  width: 70,
                  child: best == null
                      ? null
                      : Semantics(
                          label: 'Best ${runTimeInWords(best)}',
                          excludeSemantics: true,
                          child: Text(
                            runTime(best),
                            textAlign: TextAlign.end,
                            style: TextStyle(
                              fontSize: 14,
                              color: context.palette.muted,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                ),
              IconButton(
                tooltip: 'Remove ${name.isEmpty ? 'split ${at + 1}' : name}',
                iconSize: 18,
                icon: const Icon(Icons.close),
                onPressed: () => _remove(field),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _keys(Hotkeys hotkeys) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 4,
    children: [
      Semantics(
        header: true,
        child: const Text(
          'Hotkeys',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
      ),
      HotkeySettings(
        hotkeys: hotkeys,
        system: KeySystem.current,
        only: RunHotkey.values,
        names: const {
          RunHotkey.split: 'Start, then split',
          RunHotkey.undo: 'Undo a split',
          RunHotkey.stop: 'Stop',
        },
      ),
      const Muted(
        'They work without a call too, also while a game is in front.',
      ),
    ],
  );
}
