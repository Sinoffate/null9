import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../permissions/models.dart';
import '../permissions/parts.dart';
import '../permissions/ranks.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'menu_parts.dart';
import 'parts.dart';

/// What a heading in the list can say, in characters, as the server counts them.
const longestHeading = 40;

/// How a sentence names [spacer].
String spacerName(ChannelSpacer spacer) => switch (spacer.style) {
  SpacerStyle.heading => spacer.text,
  SpacerStyle.line => 'this line',
  SpacerStyle.gap => 'this gap',
};

/// Who gets the spacers in a group, or outside every group.
String whoSeesSpacers(Session session, String? groupId) => switch (session
    .groupOf(groupId)) {
  final group? =>
    'Only people who can view ${group.name} itself see it. Someone who can view just '
        'one of its channels does not.',
  null => 'Everyone on the server sees it.',
};

/// The rows that people see who cannot change them. Where channels between two gaps or
/// lines are hidden from someone, one of the two is enough.
List<ListRow> withoutDoubles(List<ListRow> rows) {
  bool isPlain(ListRow row) =>
      row is ChannelSpacer && row.style != SpacerStyle.heading;
  final kept = <ListRow>[];
  for (final row in rows) {
    if (isPlain(row) && kept.isNotEmpty && isPlain(kept.last)) {
      // A line says more than a gap.
      if ((row as ChannelSpacer).style == SpacerStyle.line) kept.last = row;
    } else {
      kept.add(row);
    }
  }
  return kept;
}

/// A gap, a line or a heading between channels. With [focusNode] it can have the focus, for
/// someone who may change it.
class SpacerRow extends StatelessWidget {
  const SpacerRow({
    super.key,
    required this.spacer,
    this.actions = const [],
    this.focusNode,
  });

  final ChannelSpacer spacer;

  /// What a screen reader offers here.
  final List<MenuAction> actions;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isHeading = spacer.style == SpacerStyle.heading;
    final Widget row = isHeading
        ? Padding(
            // Where the names of channels start, because at the edge it would look like
            // the name of a group.
            padding: EdgeInsets.fromLTRB(
              spacer.align == SpacerAlign.left ? 38 : 12,
              10,
              12,
              4,
            ),
            child: Text(
              spacer.text,
              textAlign: switch (spacer.align) {
                SpacerAlign.left => TextAlign.left,
                SpacerAlign.center => TextAlign.center,
                SpacerAlign.right => TextAlign.right,
              },
              style: TextStyle(fontSize: 14, color: palette.listMuted),
            ),
          )
        : SizedBox(
            height: 24,
            child: spacer.style == SpacerStyle.gap
                ? null
                : Center(
                    child: Container(
                      height: 1,
                      margin: const EdgeInsets.symmetric(horizontal: 12),
                      color: palette.listMuted.withValues(alpha: 0.5),
                    ),
                  ),
          );
    // Gaps and lines say nothing, except to someone who can change them.
    if (!isHeading && actions.isEmpty) return ExcludeSemantics(child: row);
    final spoken = Semantics(
      container: true,
      header: isHeading,
      label: switch (spacer.style) {
        SpacerStyle.heading => spacer.text,
        SpacerStyle.line => 'Line',
        SpacerStyle.gap => 'Gap',
      },
      excludeSemantics: true,
      customSemanticsActions: {
        for (final action in actions)
          CustomSemanticsAction(label: action.spoken): action.onPressed,
      },
      child: row,
    );
    return actions.isEmpty
        ? spoken
        : _Focusable(focusNode: focusNode, child: spoken);
  }
}

/// Shows when it has the focus. A press does nothing.
class _Focusable extends StatefulWidget {
  const _Focusable({required this.child, this.focusNode});

  final FocusNode? focusNode;
  final Widget child;

  @override
  State<_Focusable> createState() => _FocusableState();
}

class _FocusableState extends State<_Focusable> {
  bool _isShown = false;

  @override
  Widget build(BuildContext context) => FocusableActionDetector(
    focusNode: widget.focusNode,
    includeFocusSemantics: false,
    onShowFocusHighlight: (isShown) => setState(() => _isShown = isShown),
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: _isShown ? context.palette.selection : null,
        borderRadius: context.palette.corners,
      ),
      child: widget.child,
    ),
  );
}

/// Asks for a new spacer, right after the row [after] in the same place. No [after] puts it
/// first.
Future<void> showNewSpacer(
  BuildContext context,
  Session session, {
  required ChannelKind kind,
  required String? groupId,
  required String? after,
}) => showDialog<void>(
  context: context,
  builder: (_) => _SpacerDialog(
    session: session,
    groupId: groupId,
    onSaved: (style, text, align, groupId) async {
      await session.api.permissions.createSpacer(
        session.serverId!,
        SpacerChange(
          style: style,
          kind: kind,
          text: text,
          align: align,
          group: (id: groupId),
          after: (id: after),
        ),
      );
      await session.reload();
    },
  ),
);

/// Asks how to change [spacer]. [mayMoveTo] holds the groups it can go to, with null for
/// none.
Future<void> showSpacer(
  BuildContext context,
  Session session,
  ChannelSpacer spacer, {
  required List<String?> mayMoveTo,
}) => showDialog<void>(
  context: context,
  builder: (_) => _SpacerDialog(
    session: session,
    spacer: spacer,
    groupId: spacer.groupId,
    mayMoveTo: mayMoveTo,
    onSaved: (style, text, align, groupId) async {
      await session.api.permissions.saveSpacer(
        session.serverId!,
        spacer.id,
        SpacerChange(
          style: style,
          text: text,
          align: align,
          group: groupId == spacer.groupId ? null : (id: groupId),
        ),
      );
      await session.reload();
    },
  ),
);

class _SpacerDialog extends StatefulWidget {
  const _SpacerDialog({
    required this.session,
    required this.groupId,
    required this.onSaved,
    this.spacer,
    this.mayMoveTo = const [],
  });

  final Session session;
  final String? groupId;

  /// Null for a new one.
  final ChannelSpacer? spacer;
  final List<String?> mayMoveTo;
  final Future<void> Function(
    SpacerStyle style,
    String text,
    SpacerAlign align,
    String? groupId,
  )
  onSaved;

  @override
  State<_SpacerDialog> createState() => _SpacerDialogState();
}

class _SpacerDialogState extends State<_SpacerDialog> {
  late SpacerStyle _style = widget.spacer?.style ?? SpacerStyle.heading;
  late SpacerAlign _align = widget.spacer?.align ?? SpacerAlign.left;
  late String? _groupId = widget.groupId;
  late final _text = TextEditingController(text: widget.spacer?.text)
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.spacer?.text.length ?? 0,
    );

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() {
    final text = _text.text.trim();
    final isHeading = _style == SpacerStyle.heading;
    if (isHeading && text.isEmpty) {
      throw const FormatException('Type what the heading says.');
    }
    if (isHeading && text.runes.length > longestHeading) {
      throw const FormatException(
        'A heading has room for $longestHeading characters.',
      );
    }
    return widget.onSaved(_style, isHeading ? text : '', _align, _groupId);
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final isNew = widget.spacer == null;
    return ActionDialog(
      session: session,
      title: isNew ? 'Add a spacer' : 'Change ${spacerName(widget.spacer!)}',
      action: isNew ? 'Add' : 'Save',
      onAction: _save,
      children: [
        LabelledChoice(
          label: 'Kind',
          values: const {
            SpacerStyle.heading: 'Heading',
            SpacerStyle.line: 'Line',
            SpacerStyle.gap: 'Gap',
          },
          value: _style,
          onChanged: (style) => setState(() => _style = style),
        ),
        if (_style == SpacerStyle.heading) ...[
          LabelledField(
            label: 'What it says',
            hint: 'For example, Games',
            controller: _text,
            autofocus: true,
          ),
          LabelledChoice(
            label: 'Where it stands',
            isShown: true,
            values: const {
              SpacerAlign.left: 'Left',
              SpacerAlign.center: 'Center',
              SpacerAlign.right: 'Right',
            },
            value: _align,
            onChanged: (align) => setState(() => _align = align),
          ),
        ],
        if (widget.mayMoveTo.length > 1)
          DropdownButtonFormField<String?>(
            initialValue: _groupId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Group'),
            items: [
              for (final id in widget.mayMoveTo)
                DropdownMenuItem(
                  value: id,
                  child: Text(switch (session.groupOf(id)) {
                    final group? => session.pathOf(group),
                    null => 'No group',
                  }, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (id) => setState(() => _groupId = id),
          ),
        Muted(whoSeesSpacers(session, _groupId)),
      ],
    );
  }
}

/// A row of choices that shows them all.
class LabelledChoice<T extends Object> extends StatelessWidget {
  const LabelledChoice({
    super.key,
    required this.label,
    this.isShown = false,
    required this.values,
    required this.value,
    required this.onChanged,
  });

  final String label;

  /// Whether the label can be seen, or is only for screen readers.
  final bool isShown;
  final Map<T, String> values;
  final T value;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    explicitChildNodes: true,
    label: label,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        if (isShown)
          ExcludeSemantics(
            child: Text(label, style: const TextStyle(fontSize: 15)),
          ),
        SegmentedButton<T>(
          showSelectedIcon: false,
          style: SegmentedButton.styleFrom(
            backgroundColor: context.palette.panel,
            foregroundColor: context.palette.text,
            selectedBackgroundColor: context.palette.text,
            selectedForegroundColor: context.palette.main,
            side: BorderSide(color: context.palette.muted),
            shape: RoundedRectangleBorder(
              borderRadius: context.palette.corners,
            ),
            minimumSize: const Size(48, 48),
          ),
          segments: [
            for (final MapEntry(key: value, value: text) in values.entries)
              ButtonSegment(value: value, label: Text(text)),
          ],
          selected: {value},
          onSelectionChanged: (chosen) => onChanged(chosen.single),
        ),
      ],
    ),
  );
}
