import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../files/attach_files.dart';
import '../files/file_list.dart' show sizeText;
import '../files/file_picker.dart';
import '../files/outgoing_file.dart';
import '../permissions/parts.dart' show Muted;
import '../screens/call_places.dart';
import '../screens/mentions.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../state/timeline.dart';
import '../theme/palette.dart';
import 'channel_form.dart';
import 'form_draft.dart';

/// Has the person fill in a form of [channel]. Answers whether they sent it.
Future<bool> fillInForm(
  BuildContext context,
  Session session,
  Channel channel,
  FormTitle title,
) async {
  final isSent = await showCallWindow<bool>(
    context,
    FormWindow(
      session: session,
      channel: channel,
      name: title.name,
      settings: CallPlaces.of(context).settings,
      formId: title.id,
    ),
  );
  return isSent ?? false;
}

/// Shows [form] as others will see it. Nothing in it is kept or sent.
Future<void> previewForm(
  BuildContext context,
  Session session,
  Channel channel,
  ChannelForm form,
) => showCallWindow<void>(
  context,
  FormWindow.preview(session: session, channel: channel, form: form),
);

class FormWindow extends StatefulWidget {
  const FormWindow({
    super.key,
    required this.session,
    required this.channel,
    required this.name,
    required Settings this.settings,
    required String this.formId,
    this.picker = const SystemFilePicker(),
  }) : preview = null;

  FormWindow.preview({
    super.key,
    required this.session,
    required this.channel,
    required ChannelForm form,
  }) : name = form.name,
       preview = form,
       settings = null,
       formId = null,
       picker = const SystemFilePicker();

  final Session session;
  final Channel channel;

  /// Until the form is there.
  final String name;

  /// Where a draft is kept. Null for a preview.
  final Settings? settings;
  final String? formId;
  final ChannelForm? preview;
  final FilePicker picker;

  @override
  State<FormWindow> createState() => _FormWindowState();
}

/// A field on screen.
class _Field {
  _Field(this.asked, String text) : text = TextEditingController(text: text);

  final AskedField asked;

  /// Only for something written.
  final TextEditingController text;
  final focus = FocusNode();
  final place = GlobalKey();

  void dispose() {
    text.dispose();
    focus.dispose();
  }
}

class _FormWindowState extends State<FormWindow> {
  late final FormDraft _draft;
  late final Timeline? _timeline;
  ChannelForm? _form;
  List<_Field> _fields = const [];

  /// The form was removed, so that nothing can be sent.
  bool _isGone = false;
  ApiException? _loadProblem;

  /// The names of the fields that are new since the person began. Null if nothing changed.
  List<String>? _fresh;
  final Map<String, String> _problems = {};
  ApiException? _sendProblem;
  String? _notice;
  bool _isSending = false;
  Timer? _saving;

  bool get _isPreview => widget.preview != null;
  Map<String, OutgoingFile> get _files => _timeline?.formFiles ?? const {};

  @override
  void initState() {
    super.initState();
    if (widget.preview case final form?) {
      _draft = FormDraft();
      _timeline = null;
      _show(form);
    } else {
      _draft =
          widget.settings!.formDraft(_accountId, widget.formId!) ?? FormDraft();
      _timeline = widget.session.timelineOf(widget.channel);
      unawaited(_load());
    }
  }

  String get _accountId => widget.session.signedInId;

  @override
  void dispose() {
    if (_saving?.isActive ?? false) {
      _saving!.cancel();
      // What listens to the settings can't be built again right now.
      scheduleMicrotask(_save);
    }
    for (final field in _fields) {
      field.dispose();
    }
    super.dispose();
  }

  void _save() {
    if (widget.session.areFormsErased) return;
    widget.settings?.saveFormDraft(_accountId, widget.formId!, _draft);
  }

  void _saveSoon() {
    if (_isPreview) return;
    _saving?.cancel();
    _saving = Timer(const Duration(seconds: 1), _save);
  }

  Future<void> _load() async {
    setState(() => _loadProblem = null);
    try {
      final all = await widget.session.api.forms(widget.channel.id);
      if (!mounted) return;
      setState(
        () => _show(all.where((form) => form.id == widget.formId).firstOrNull),
      );
    } on ApiException catch (error) {
      if (mounted) setState(() => _loadProblem = error);
    }
  }

  /// Shows [form] with what is written so far, or says that it is gone.
  void _show(ChannelForm? form) {
    final hadVersion = _draft.version;
    final fresh = _draft.moveTo(form);
    if (hadVersion > 0 && form?.version != hadVersion) {
      _fresh = _draft.isEmpty ? null : fresh;
      _saveSoon();
    }
    final old = _fields;
    _form = form;
    _isGone = form == null;
    _problems.clear();
    _fields = [
      for (final asked in form?.fields ?? const <AskedField>[])
        _Field(
          asked,
          asked.kind.isWritten ? _draft.values[asked.id] as String? ?? '' : '',
        ),
    ];
    // Their fields still use them until the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final field in old) {
        field.dispose();
      }
    });
  }

  void _write(_Field field, Object? value) => setState(() {
    _draft.write(field.asked.id, value);
    _problems.remove(field.asked.id);
    _sendProblem = null;
    _notice = null;
    _saveSoon();
  });

  bool get _mayAttach =>
      widget.channel.may('attach_files') &&
      widget.session.server?.maxFileBytes != null;

  Future<void> _pick(_Field field) async {
    final id = field.asked.id;
    var isFull = false;
    final problems = await pickFiles(
      context,
      widget.picker,
      maxFileBytes: widget.session.server!.maxFileBytes!,
      noRoom: () => isFull ? 'Only one file fits here.' : null,
      add: (file) {
        isFull = true;
        _putFile(id, file);
      },
    );
    // A message behind this window would go unseen.
    if (problems.isNotEmpty && mounted) {
      setState(() => _problems[id] = problems.join('\n'));
    }
  }

  void _putFile(String fieldId, OutgoingFile? file) {
    final old = _files[fieldId];
    if (old?.id case final id?) unawaited(_forget(id));
    if (file == null) {
      _files.remove(fieldId);
    } else {
      _files[fieldId] = file;
    }
    _draft.changed();
    if (!mounted) return;
    setState(() => _problems.remove(fieldId));
  }

  /// The server drops it after a day if this fails.
  Future<void> _forget(String fileId) async {
    try {
      await widget.session.api.cancelFile(fileId);
    } on ApiException {
      // Nothing depends on it.
    }
  }

  /// What is wrong with a field, as far as the app can tell.
  String? _problemOf(AskedField asked) {
    if (asked.kind == FieldKind.file) {
      return asked.isRequired && _mayAttach && _files[asked.id] == null
          ? _wrong('missing', asked)
          : null;
    }
    final value = _draft.values[asked.id];
    if (value == null) {
      return asked.isRequired ? _wrong('missing', asked) : null;
    }
    final over = switch (asked.kind) {
      FieldKind.line => '$value'.trim().runes.length - 300,
      FieldKind.lines => '$value'.trimRight().runes.length - 4000,
      _ => 0,
    };
    return over > 0 ? '$over characters too long to send.' : null;
  }

  /// Words for a [code] of the server.
  static String _wrong(String code, AskedField asked) => switch (code) {
    'missing' => 'Fill this in, then you can send it.',
    'too_long' => 'This is too long to send.',
    'not_a_choice' => 'Choose something from the list.',
    _ when asked.kind == FieldKind.file => 'Choose the file again.',
    _ => "This can't be sent as it is.",
  };

  void _say(Map<String, String> problems) {
    setState(() => _problems.addAll(problems));
    final first = _fields
        .where((field) => _problems.containsKey(field.asked.id))
        .firstOrNull;
    if (first == null) return;
    first.focus.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (first.place.currentContext case final place?) {
        unawaited(Scrollable.ensureVisible(place, alignment: 0.2));
      }
    });
  }

  Future<void> _send() async {
    final form = _form!;
    final problems = {
      for (final asked in form.fields) asked.id: ?_problemOf(asked),
    };
    if (problems.isNotEmpty) return _say(problems);
    final files = {
      if (_mayAttach)
        for (final asked in form.fields)
          if (asked.kind == FieldKind.file) asked.id: ?_files[asked.id],
    };
    if (files.isEmpty && _draft.values.isEmpty) {
      return setState(() => _notice = 'Fill in something first.');
    }
    setState(() {
      _isSending = true;
      _sendProblem = null;
      _notice = null;
    });
    final timeline = _timeline!;
    final settings = widget.settings!;
    try {
      await timeline.sendForm(
        (
          id: form.id,
          version: form.version,
          answers: {
            for (final asked in form.fields)
              if (_draft.values[asked.id] case final value?)
                asked.id: asked.kind.isWritten
                    ? writeMentions('$value', widget.session.members)
                    : value,
          },
        ),
        files: files,
        nonce: _draft.nonce,
      );
      // Also when the window was closed meanwhile.
      _saving?.cancel();
      timeline.formFiles.removeWhere((id, _) => files.containsKey(id));
      settings.saveFormDraft(_accountId, form.id, null);
      if (mounted) Navigator.pop(context, true);
      return;
    } on ApiException catch (error) {
      if (!mounted) return;
      if (error.problem == ApiProblem.formChanged) {
        await _load();
      } else if (error.fields.isNotEmpty) {
        _say({
          for (final asked in form.fields)
            if (error.fields[asked.id] case final code?)
              asked.id: _wrong(code, asked),
        });
        for (final MapEntry(key: id, value: file) in files.entries) {
          if (!error.fields.containsKey(id)) continue;
          file
            ..id = null
            ..isUploaded = false;
        }
      } else {
        _sendProblem = error;
      }
    } on FileSystemException {
      _notice = 'A file could not be read. Is it still there?';
    }
    if (mounted) setState(() => _isSending = false);
  }

  Widget _input(_Field field) {
    final asked = field.asked;
    final hint = asked.hint.isEmpty ? null : asked.hint;
    switch (asked.kind) {
      case FieldKind.line || FieldKind.lines:
        final isLine = asked.kind == FieldKind.line;
        return TextField(
          controller: field.text,
          focusNode: field.focus,
          enabled: !_isSending,
          minLines: isLine ? 1 : 3,
          maxLines: isLine ? 1 : 10,
          textCapitalization: TextCapitalization.sentences,
          textInputAction: isLine
              ? TextInputAction.next
              : TextInputAction.newline,
          onChanged: (text) => _write(field, text),
          decoration: InputDecoration(hintText: hint),
        );
      case FieldKind.choice:
        return DropdownButtonFormField<String?>(
          initialValue: _draft.values[asked.id] as String?,
          focusNode: field.focus,
          isExpanded: true,
          hint: hint == null ? null : Text(hint),
          items: [
            if (!asked.isRequired) const DropdownMenuItem(child: Text('')),
            for (final choice in asked.choices)
              DropdownMenuItem(value: choice, child: Text(choice)),
          ],
          onChanged: _isSending ? null : (choice) => _write(field, choice),
        );
      case FieldKind.yesNo:
        final value = _draft.values[asked.id];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            if (hint != null) Muted(hint),
            Wrap(
              spacing: 8,
              children: [
                for (final isYes in [true, false])
                  ChoiceChip(
                    focusNode: isYes ? field.focus : null,
                    label: Text(isYes ? 'Yes' : 'No'),
                    selected: value == isYes,
                    // Pressing it again takes it back.
                    onSelected: _isSending
                        ? null
                        : (chosen) => _write(field, chosen ? isYes : null),
                  ),
              ],
            ),
          ],
        );
      case FieldKind.file:
        final file = _files[asked.id];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            if (!_mayAttach && !_isPreview)
              const Muted("You can't attach files here")
            else ...[
              Muted(
                file == null
                    ? hint ?? 'One file'
                    : '${file.pickedName}, ${sizeText(file.size)}',
              ),
              if (file?.isCleaned ?? false)
                const Muted('Place, time and camera were taken out of it.'),
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton.icon(
                    focusNode: field.focus,
                    onPressed: _isSending || _isPreview
                        ? null
                        : () => unawaited(_pick(field)),
                    icon: const Icon(Icons.insert_drive_file_outlined),
                    label: Text(
                      file == null ? 'Choose a file' : 'Choose another',
                    ),
                  ),
                  if (file != null)
                    TextButton(
                      onPressed: _isSending
                          ? null
                          : () => _putFile(asked.id, null),
                      child: const Text('Take it out'),
                    ),
                ],
              ),
            ],
          ],
        );
    }
  }

  Widget _field(_Field field) {
    final palette = context.palette;
    final asked = field.asked;
    const needed = 'has to be filled in';
    return Column(
      key: field.place,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        ExcludeSemantics(
          child: Text.rich(
            TextSpan(
              text: asked.name,
              children: [
                if (asked.isRequired)
                  TextSpan(
                    text: ' ($needed)',
                    style: TextStyle(color: palette.muted),
                  ),
              ],
            ),
            style: const TextStyle(fontSize: 15),
          ),
        ),
        Semantics(
          container: !asked.kind.isWritten,
          explicitChildNodes: !asked.kind.isWritten,
          label: asked.isRequired ? '${asked.name}, $needed' : asked.name,
          child: _input(field),
        ),
        if (_problems[asked.id] case final problem?)
          Row(
            spacing: 6,
            children: [
              Icon(
                Icons.warning_amber_rounded,
                size: 18,
                color: palette.danger,
              ),
              Expanded(child: Problem(problem)),
            ],
          ),
      ],
    );
  }

  /// What was written into fields that are gone.
  Widget _lost(({String name, String text}) one) => Row(
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (one.name.isNotEmpty) Muted(one.name),
            SelectableText(one.text, style: const TextStyle(fontSize: 16)),
          ],
        ),
      ),
      IconButton(
        tooltip: 'Copy what you wrote for ${one.name}',
        icon: const Icon(Icons.copy_outlined),
        onPressed: () => Clipboard.setData(ClipboardData(text: one.text)),
      ),
    ],
  );

  void _throwAway() {
    _saving?.cancel();
    widget.settings!.saveFormDraft(_accountId, widget.formId!, null);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final lost = _draft.lost;
    final isPhone = MediaQuery.sizeOf(context).width < phoneWidth;
    final isLoading = _form == null && !_isGone;
    return CallWindow(
      title: _form?.name ?? widget.name,
      width: 510,
      before: isPhone || _isPreview || isLoading || _isGone
          ? null
          : const Muted('Kept on this device until you send it'),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        if (_isGone)
          FilledButton(
            onPressed: _throwAway,
            child: const Text('Throw it away'),
          )
        else if (!_isPreview)
          FilledButton(
            onPressed: _isSending || _form == null
                ? null
                : () => unawaited(_send()),
            child: const Text('Send'),
          ),
      ],
      children: [
        if (_isPreview)
          const Muted('This is how others see it. Nothing here is sent.'),
        if (_loadProblem case final problem?)
          Note(
            title: 'The form could not be loaded.',
            text: problem.message,
            action: OutlinedButton(
              onPressed: () => unawaited(_load()),
              child: const Text('Try again'),
            ),
          )
        else if (isLoading)
          const Text('Loading the form…'),
        if (_isGone)
          Note(
            icon: Icons.info_outline,
            title: 'This form was removed.',
            text: lost.isEmpty
                ? 'It can\'t be sent any more.'
                : 'You can still copy what you wrote.',
          )
        else if (_fresh case final fresh?)
          Note(
            icon: Icons.info_outline,
            title: 'The form just changed.',
            text: [
              if (fresh.isNotEmpty)
                '${[for (final name in fresh) '"$name"'].join(', ')} '
                    '${fresh.length == 1 ? 'is' : 'are'} new.',
              lost.isEmpty
                  ? 'What you typed in the other fields is still there.'
                  : 'What has no field any more is below, to copy.',
            ].join(' '),
          ),
        if (_form != null)
          Row(
            spacing: 10,
            children: [
              Icon(Icons.info_outline, size: 20, color: context.palette.muted),
              Expanded(
                child: Muted(
                  'Everyone who can see ${widget.channel.name} reads this. Put '
                  'no passwords in it.',
                ),
              ),
            ],
          ),
        for (final field in _fields) _field(field),
        for (final one in lost) _lost(one),
        if (_notice case final notice?) Problem(notice),
        if (_sendProblem case final problem?)
          Note(
            title: 'The form was not sent.',
            text: '${problem.message} Everything you typed is kept.',
            action: FilledButton(
              onPressed: () => unawaited(_send()),
              child: const Text('Try again'),
            ),
          ),
      ],
    );
  }
}
