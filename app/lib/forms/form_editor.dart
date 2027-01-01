import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../permissions/parts.dart' show Muted;
import '../screens/call_places.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'channel_form.dart';
import 'form_window.dart';

/// Has the person change [form], or make one that starts like it. Answers whether they saved
/// it.
Future<bool> editForm(
  BuildContext context,
  Session session,
  Channel channel,
  ChannelForm form,
) async {
  final isSaved = await showCallWindow<bool>(
    context,
    _FormEditor(session: session, channel: channel, form: form),
    closesBeside: false,
  );
  return isSaved ?? false;
}

class _FormEditor extends StatefulWidget {
  const _FormEditor({
    required this.session,
    required this.channel,
    required this.form,
  });

  final Session session;
  final Channel channel;
  final ChannelForm form;

  @override
  State<_FormEditor> createState() => _FormEditorState();
}

/// A field as someone changes it.
class _Field {
  _Field(AskedField field)
    : id = field.id,
      kind = field.kind,
      name = TextEditingController(text: field.name),
      hint = TextEditingController(text: field.hint),
      choices = TextEditingController(text: field.choices.join('\n')),
      isRequired = field.isRequired;

  final String id;
  FieldKind kind;
  final TextEditingController name;
  final TextEditingController hint;

  /// One on each line.
  final TextEditingController choices;
  bool isRequired;

  AskedField get asked => AskedField(
    id: id,
    kind: kind,
    name: name.text.trim(),
    hint: hint.text.trim(),
    isRequired: isRequired,
    choices: [
      if (kind == FieldKind.choice)
        for (final line in choices.text.split('\n'))
          if (line.trim().isNotEmpty) line.trim(),
    ],
  );

  void dispose() {
    name.dispose();
    hint.dispose();
    choices.dispose();
  }
}

class _FormEditorState extends State<_FormEditor> {
  late final _name = TextEditingController(text: widget.form.name);
  late final _fields = [for (final field in widget.form.fields) _Field(field)];

  /// The one field that can be changed now.
  _Field? _open;
  bool _isSaving = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    if (_fields.isEmpty) _add();
  }

  @override
  void dispose() {
    _name.dispose();
    for (final field in _fields) {
      field.dispose();
    }
    super.dispose();
  }

  ChannelForm get _form => ChannelForm(
    id: widget.form.id,
    version: widget.form.version,
    name: _name.text.trim(),
    fields: [for (final field in _fields) field.asked],
  );

  void _changed() => setState(() => _problem = null);

  void _add() {
    _open = _Field(const AskedField(kind: FieldKind.line, name: ''));
    _fields.add(_open!);
  }

  void _remove(_Field field) {
    _fields.remove(field);
    _open = null;
    _changed();
    // It is still on screen until the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => field.dispose());
  }

  void _move(int from, int to) {
    if (to < 0 || to >= _fields.length) return;
    _fields.insert(to, _fields.removeAt(from));
    _changed();
  }

  /// What has to change first, and shows the field that it is about.
  String? _findProblem(ChannelForm form) {
    if (form.name.isEmpty) return 'Give the form a name.';
    if (form.fields.isEmpty) return 'Add a field first.';
    final names = <String>{};
    for (final (at, field) in form.fields.indexed) {
      final problem = field.name.isEmpty
          ? 'Give this field a name.'
          : !names.add(field.name)
          ? 'Two fields are called "${field.name}".'
          : field.kind != FieldKind.choice
          ? null
          : field.choices.length < 2 ||
                field.choices.length > ChannelForm.mostChoices
          ? 'Write 2 to ${ChannelForm.mostChoices} choices, one on each line.'
          : field.choices.toSet().length < field.choices.length
          ? 'Two choices are the same.'
          : null;
      if (problem == null) continue;
      _open = _fields[at];
      return problem;
    }
    return null;
  }

  /// Answers whether the form is fine as it is.
  bool _check() {
    setState(() => _problem = _findProblem(_form));
    return _problem == null;
  }

  Future<void> _save() async {
    if (!_check()) return;
    setState(() => _isSaving = true);
    final api = widget.session.api;
    try {
      await (_form.id.isEmpty
          ? api.createForm(widget.channel.id, _form)
          : api.changeForm(_form));
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _problem = error.problem == ApiProblem.formChanged
            ? 'Someone else just changed or removed this form. Close this and '
                  'open the form again.'
            : error.message;
      });
    }
  }

  Widget _head(int at) {
    final palette = context.palette;
    final field = _fields[at];
    final isOpen = field == _open;
    final name = field.name.text.trim();
    return Row(
      children: [
        ReorderableDragStartListener(
          index: at,
          enabled: !_isSaving,
          child: MouseRegion(
            cursor: SystemMouseCursors.grab,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Icon(Icons.drag_indicator, size: 20, color: palette.muted),
            ),
          ),
        ),
        Expanded(
          child: Semantics(
            expanded: isOpen,
            child: InkWell(
              borderRadius: palette.corners,
              onTap: () => setState(() => _open = isOpen ? null : field),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name.isEmpty ? 'New field' : name,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: isOpen ? FontWeight.bold : null,
                            ),
                          ),
                          Muted(
                            '${field.kind.words}'
                            '${field.isRequired ? ', has to be filled in' : ''}',
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Icon(
                        isOpen ? Icons.expand_less : Icons.expand_more,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _details(_Field field, {required bool isPhone}) {
    final name = LabelledField(
      label: 'Name',
      controller: field.name,
      isEnabled: !_isSaving,
      autofocus: field.name.text.isEmpty,
      onChanged: (_) => _changed(),
    );
    final kind = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        const ExcludeSemantics(
          child: Text('Kind', style: TextStyle(fontSize: 15)),
        ),
        Semantics(
          label: 'Kind',
          child: DropdownButtonFormField<FieldKind>(
            initialValue: field.kind,
            isExpanded: true,
            items: [
              for (final kind in FieldKind.values)
                DropdownMenuItem(value: kind, child: Text(kind.words)),
            ],
            onChanged: _isSaving
                ? null
                : (kind) {
                    field.kind = kind ?? field.kind;
                    _changed();
                  },
          ),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          if (isPhone) ...[
            name,
            kind,
          ] else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 12,
              children: [
                Expanded(child: name),
                Expanded(child: kind),
              ],
            ),
          if (field.kind == FieldKind.choice)
            LabelledField(
              label: 'Choices, one on each line',
              controller: field.choices,
              lines: 4,
              isEnabled: !_isSaving,
              onChanged: (_) => _changed(),
            ),
          LabelledField(
            label: 'Hint',
            controller: field.hint,
            isEnabled: !_isSaving,
            onChanged: (_) => _changed(),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('Has to be filled in'),
            value: field.isRequired,
            onChanged: _isSaving
                ? null
                : (isRequired) {
                    field.isRequired = isRequired ?? false;
                    _changed();
                  },
          ),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: OutlinedButton.icon(
              onPressed: _isSaving ? null : () => _remove(field),
              icon: const Icon(Icons.delete_outline),
              label: const Text('Take it out'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(int at, {required bool isPhone}) {
    final palette = context.palette;
    final field = _fields[at];
    final isOpen = field == _open;
    final line = BorderSide(color: palette.line);
    return CallbackShortcuts(
      key: ObjectKey(field),
      bindings: {
        if (!_isSaving) ...{
          const SingleActivator(LogicalKeyboardKey.arrowUp, alt: true): () =>
              _move(at, at - 1),
          const SingleActivator(LogicalKeyboardKey.arrowDown, alt: true): () =>
              _move(at, at + 1),
        },
      },
      child: Material(
        color: Colors.transparent,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: isOpen ? Border.fromBorderSide(line) : Border(bottom: line),
            borderRadius: isOpen ? palette.corners : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _head(at),
              if (isOpen) _details(field, isPhone: isPhone),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _content({required bool isPhone}) => [
    LabelledField(
      label: 'Name of the form',
      controller: _name,
      isEnabled: !_isSaving,
      onChanged: (_) => _changed(),
    ),
    Row(
      children: [
        const Expanded(child: PageHeading('Fields', size: 16)),
        Muted('${_fields.length} of ${ChannelForm.mostFields}'),
      ],
    ),
    ReorderableListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      itemCount: _fields.length,
      onReorderItem: _move,
      itemBuilder: (_, at) => _row(at, isPhone: isPhone),
    ),
    if (_fields.length < ChannelForm.mostFields)
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: OutlinedButton.icon(
          onPressed: _isSaving
              ? null
              : () {
                  _add();
                  _changed();
                },
          icon: const Icon(Icons.add),
          label: const Text('Add a field'),
        ),
      ),
    if (_problem case final problem?) Problem(problem),
  ];

  @override
  Widget build(BuildContext context) {
    final title = 'A form for ${widget.channel.name}';
    final preview = OutlinedButton.icon(
      onPressed: () {
        if (!_check()) return;
        unawaited(previewForm(context, widget.session, widget.channel, _form));
      },
      icon: const Icon(Icons.visibility_outlined),
      label: const Text('Show how it looks'),
    );
    final actions = [
      OutlinedButton(
        onPressed: _isSaving ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _isSaving ? null : () => unawaited(_save()),
        child: const Text('Save the form'),
      ),
    ];
    if (MediaQuery.sizeOf(context).width < phoneWidth) {
      return CallWindow(
        title: title,
        before: preview,
        actions: actions,
        children: _content(isPhone: true),
      );
    }
    // The other windows measure what is in them, and the list of fields can't be measured.
    return Visibility.maintain(
      visible: ModalRoute.isCurrentOf(context) ?? true,
      child: Dialog(
        child: SizedBox(
          width: 620,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 16, 16, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(title, style: windowTitle(context)),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 14,
                    children: _content(isPhone: false),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 14, 24, 20),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    preview,
                    Wrap(spacing: 10, runSpacing: 10, children: actions),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
