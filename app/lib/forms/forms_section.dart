import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../permissions/models.dart';
import '../permissions/parts.dart';
import '../screens/menu_parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import 'channel_form.dart';
import 'form_editor.dart';

/// The forms of [channel], in its settings. They are saved at once.
class FormsSection extends StatefulWidget {
  const FormsSection({
    super.key,
    required this.session,
    required this.channel,
    required this.isFormOnly,
    required this.onFormOnly,
  });

  final Session session;

  /// As it is now.
  final Channel channel;

  /// What the switch shows. The person may not have saved it yet.
  final bool isFormOnly;

  /// Null means that nobody has to save it.
  final ValueChanged<bool?> onFormOnly;

  @override
  State<FormsSection> createState() => _FormsSectionState();
}

class _FormsSectionState extends State<FormsSection> {
  List<ChannelForm>? _forms;
  ApiException? _problem;

  Session get _session => widget.session;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(FormsSection old) {
    super.didUpdateWidget(old);
    if (!listEquals(old.channel.forms, widget.channel.forms)) {
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    ApiException? problem;
    List<ChannelForm>? forms;
    try {
      forms = await _session.api.forms(widget.channel.id);
    } on ApiException catch (error) {
      problem = error;
    }
    if (!mounted) return;
    setState(() {
      _forms = forms ?? _forms;
      _problem = problem;
    });
  }

  Future<void> _edit(ChannelForm form) async {
    if (await editForm(context, _session, widget.channel, form)) {
      await _session.reload();
    }
  }

  Future<void> _add() async {
    final form = await showDialog<ChannelForm>(
      context: context,
      builder: (_) => const _StartFrom(),
    );
    if (form != null && mounted) await _edit(form);
  }

  Future<void> _delete(ChannelForm form) async {
    final isOnly = widget.channel.forms.length == 1;
    final opens = isOnly && widget.channel.isFormOnly;
    await askFirst(
      context,
      _session,
      title: 'Delete "${form.name}"?',
      text: [
        'Messages that were made with it stay.',
        if (opens) 'As it is the only form, everyone can write here again.',
      ].join(' '),
      action: 'Delete it',
      onAction: () async {
        final api = _session.api;
        // The server keeps the last form while new messages need one.
        if (opens) {
          await api.permissions.saveChannel(
            widget.channel.id,
            const ChannelChange(isFormOnly: false),
          );
        }
        await api.deleteForm(form.id);
        if (isOnly) widget.onFormOnly(null);
        await _session.reload();
      },
    );
  }

  Widget _row(ChannelForm form) => Row(
    spacing: 12,
    children: [
      const Icon(Icons.description_outlined),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(form.name, style: const TextStyle(fontSize: 16)),
            Muted(
              form.fields.length == 1
                  ? '1 field'
                  : '${form.fields.length} fields',
            ),
          ],
        ),
      ),
      MenuAnchor(
        menuChildren: [
          MenuRow(
            icon: Icons.edit_outlined,
            text: 'Change',
            onPressed: () => unawaited(_edit(form)),
          ),
          MenuRow(
            icon: Icons.delete_outline,
            text: 'Delete',
            onPressed: () => unawaited(_delete(form)),
          ),
        ],
        builder: (_, menu, _) => IconButton(
          tooltip: 'Options for ${form.name}',
          icon: const Icon(Icons.more_horiz),
          onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final forms = _forms;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        Row(
          children: [
            const Expanded(child: PageHeading('Forms', size: 16)),
            if (forms != null)
              Muted('${forms.length} of ${ChannelForm.mostPerChannel}'),
          ],
        ),
        const Muted('Asks for the same things each time, as in a bug report.'),
        if (_problem case final problem?)
          Note(
            title: 'The forms could not be loaded.',
            text: problem.message,
            action: OutlinedButton(
              onPressed: () => unawaited(_load()),
              child: const Text('Try again'),
            ),
          )
        else if (forms == null)
          const Text('Loading the forms…'),
        if (forms != null) ...[
          for (final form in forms) _row(form),
          if (forms.length < ChannelForm.mostPerChannel)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: OutlinedButton.icon(
                onPressed: () => unawaited(_add()),
                icon: const Icon(Icons.add),
                label: const Text('Add a form'),
              ),
            ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Only with the form'),
            subtitle: Text(
              forms.isEmpty
                  ? 'Add a form first.'
                  : 'New messages need it. Threads stay free.',
            ),
            value: widget.isFormOnly && forms.isNotEmpty,
            onChanged: forms.isEmpty ? null : widget.onFormOnly,
          ),
        ],
      ],
    );
  }
}

/// Asks what a new form starts from.
class _StartFrom extends StatelessWidget {
  const _StartFrom();

  @override
  Widget build(BuildContext context) => SimpleDialog(
    title: const Text('Add a form'),
    children: [
      for (final (:about, :form) in [
        ...readyForms,
        (
          about: 'Up to ${ChannelForm.mostFields} fields',
          form: const ChannelForm(name: '', fields: []),
        ),
      ])
        SimpleDialogOption(
          onPressed: () => Navigator.pop(context, form),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      form.name.isEmpty ? 'Start from nothing' : form.name,
                      style: const TextStyle(fontSize: 16),
                    ),
                    Muted(about),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right),
            ],
          ),
        ),
    ],
  );
}
