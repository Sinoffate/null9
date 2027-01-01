import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../permissions/parts.dart';
import '../screens/parts.dart';
import '../theme/palette.dart';
import 'names.dart';
import 'order.dart';

/// Lets someone change [order] step by step. Null if they changed their mind.
Future<PlayOrder?> changeOrder(
  BuildContext context,
  PlayOrder order, {
  required int names,
}) => showDialog(context: context, builder: (_) => _OrderWindow(order, names));

/// One step. A key of its own keeps it apart from another one like it.
class _Row {
  _Row(this.key);

  final Key key;
  final focus = FocusNode();
}

class _OrderWindow extends StatefulWidget {
  const _OrderWindow(this.order, this.names);

  final PlayOrder order;
  final int names;

  @override
  State<_OrderWindow> createState() => _OrderWindowState();
}

class _OrderWindowState extends State<_OrderWindow> {
  late PlayOrder _order = widget.order;
  late final List<_Row> _rows = [
    for (final _ in _order.steps) _Row(UniqueKey()),
  ];
  final _scroll = ScrollController();

  @override
  void dispose() {
    for (final row in _rows) {
      row.focus.dispose();
    }
    _scroll.dispose();
    super.dispose();
  }

  void _move(int from, int to) {
    if (to < 0 || to >= _rows.length || from == to) return;
    setState(() {
      _order = _order.move(from, to);
      _rows.insert(to, _rows.removeAt(from));
    });
  }

  void _step(_Row row, int by) {
    final from = _rows.indexOf(row);
    _move(from, from + by);
    // Moving the row can take the focus away.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) row.focus.requestFocus();
    });
  }

  void _remove(int at) {
    setState(() {
      _order = _order.removeAt(at);
      final row = _rows.removeAt(at);
      // The row still has it until the next frame.
      WidgetsBinding.instance.addPostFrameCallback((_) => row.focus.dispose());
    });
  }

  void _add() {
    setState(() {
      _order = _order.add();
      _rows.add(_Row(UniqueKey()));
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Change the order'),
      content: SizedBox(
        width: 460,
        height: 480,
        child: ReorderableListView.builder(
          scrollController: _scroll,
          buildDefaultDragHandles: false,
          header: const Padding(
            padding: EdgeInsets.only(bottom: 10),
            child: Muted('The coin decides later which team begins.'),
          ),
          footer: _below(),
          itemCount: _rows.length,
          onReorderItem: _move,
          itemBuilder: _row,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _order.steps.isEmpty
              ? null
              : () => Navigator.pop(context, _order),
          child: const Text('Use this order'),
        ),
      ],
    );
  }

  Widget _below() {
    final problem = _order.problemWith(widget.names);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        OutlinedButton.icon(
          onPressed: _rows.length < mostNames ? _add : null,
          icon: const Icon(Icons.add, size: 18),
          label: const Text('Add a step'),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Play the last one that is left'),
          value: _order.hasLast,
          onChanged: (isOn) => setState(() => _order = _order.withLast(isOn)),
        ),
        if (problem != null) ...[Problem(problem.what), Muted(problem.help)],
      ],
    );
  }

  Widget _row(BuildContext context, int at) {
    final palette = context.palette;
    final row = _rows[at];
    final step = _order.steps[at];
    final team = step.isFirstTeam ? 'The team that begins' : 'The other team';
    return Padding(
      key: row.key,
      padding: const EdgeInsets.only(bottom: 6),
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowUp, alt: true): () =>
              _step(row, -1),
          const SingleActivator(LogicalKeyboardKey.arrowDown, alt: true): () =>
              _step(row, 1),
        },
        child: Material(
          color: palette.main,
          borderRadius: palette.corners,
          child: Semantics(
            container: true,
            explicitChildNodes: true,
            label: 'Step ${at + 1}',
            customSemanticsActions: {
              if (at > 0)
                const CustomSemanticsAction(label: 'Move up'): () =>
                    _step(row, -1),
              if (at < _rows.length - 1)
                const CustomSemanticsAction(label: 'Move down'): () =>
                    _step(row, 1),
            },
            child: Row(
              children: [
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
                ),
                Tooltip(
                  message: 'Make it a ${step.kind.other.name}',
                  child: TextButton(
                    focusNode: row.focus,
                    onPressed: () {
                      // So that the arrow keys move this one next.
                      row.focus.requestFocus();
                      setState(() => _order = _order.turnKind(at));
                    },
                    child: Text(
                      step.kind.title,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
                Expanded(
                  child: Tooltip(
                    message: 'Give it to the other team',
                    child: TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: palette.muted,
                        alignment: AlignmentDirectional.centerStart,
                      ),
                      onPressed: () =>
                          setState(() => _order = _order.turnTeam(at)),
                      child: Text(team),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Leave out step ${at + 1}',
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () => _remove(at),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
