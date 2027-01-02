import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import '../api/models.dart' show SharedFile;
import '../api/null9_api.dart';
import '../files/attach_files.dart';
import '../files/file_list.dart' show sizeText;
import '../files/file_picker.dart';
import '../files/outgoing_file.dart';
import '../permissions/names.dart' show peopleText;
import '../permissions/parts.dart' show Muted, problemText;
import '../screens/call_places.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'audience.dart';
import 'covered_field.dart';
import 'section_draft.dart';
import 'shelf.dart';
import 'shelf_parts.dart';
import 'shelf_words.dart';
import 'shelves.dart';
import 'text_tools.dart';

/// An address or a password while someone writes it.
class _Field {
  _Field(this.kind, String value) : text = TextEditingController(text: value);

  final ShelfFieldKind kind;
  final TextEditingController text;
  final focus = FocusNode();

  /// Whether it shows although streamer mode is on.
  bool isShownAnyway = false;

  void dispose() {
    text.dispose();
    focus.dispose();
  }
}

/// A file of the section: one that it has, or one from this device.
typedef _File = ({SharedFile? here, OutgoingFile? added});

enum _Conflict { look, theirs, mine }

/// The page where someone writes a section.
class SectionEditor extends StatefulWidget {
  const SectionEditor({
    super.key,
    required this.session,
    required this.game,
    required this.section,
    required this.isConnected,
    this.picker = const SystemFilePicker(),
  });

  final Session session;
  final ShelfGame game;

  /// Null for a new one.
  final ShelfSection? section;
  final bool isConnected;
  final FilePicker picker;

  @override
  State<SectionEditor> createState() => SectionEditorState();
}

class SectionEditorState extends State<SectionEditor> {
  late final Session _session = widget.session;
  late final String _serverId = widget.game.serverId;
  late final SectionDrafts _drafts = _session.sectionDrafts;
  late final Shelves _shelves = _session.shelves;

  /// What the text builds on. Null for a new section.
  ShelfSection? _base;

  /// Of the section at the start. It can be deleted meanwhile.
  String? _sectionId;

  /// Differs from that of [_base] if the text was kept from before someone else's change.
  String? _revision;

  late final _title = TextEditingController(text: _base?.title);
  late final _text = TextEditingController(text: _base?.text);
  final _textFocus = FocusNode();
  late final List<_Field> _fields = [
    for (final field in _base?.fields ?? const <ShelfField>[])
      _Field(field.kind, field.value),
  ];
  late List<_File> _files = [
    for (final file in _base?.files ?? const <SharedFile>[])
      if (!file.isGone) (here: file, added: null),
  ];
  late final Audience _audience = Audience(
    _session,
    _serverId,
    _base?.roleIds,
    game: widget.game,
  );

  /// Whether the person said that everyone may read a new address or password.
  bool _isLeftOpen = false;
  DateTime? _foundFrom;
  Timer? _keeping;
  bool _isSaving = false;
  bool _isDone = false;
  String? _problem;

  /// Saving did not reach the server.
  bool _isUnsent = false;
  bool _isKept = false;
  List<String> _fileProblems = const [];

  @override
  void initState() {
    super.initState();
    _base = widget.section;
    _sectionId = _base?.id;
    _revision = _base?.revision;
    _shelves.mayLeave = _mayLeave;
    unawaited(_findDraft());
  }

  @override
  void dispose() {
    if (_shelves.mayLeave == _mayLeave) _shelves.mayLeave = null;
    if (_keeping?.isActive ?? false) {
      _keeping!.cancel();
      unawaited(_keep());
    }
    for (final file in _files) {
      if (!_isDone) _giveBack(file.added);
    }
    _title.dispose();
    _text.dispose();
    _textFocus.dispose();
    for (final field in _fields) {
      field.dispose();
    }
    _audience.dispose();
    super.dispose();
  }

  Future<void> _findDraft() async {
    final draft = await _drafts.find(widget.game, _sectionId);
    // Someone may have typed already.
    if (draft == null || !mounted || _hasChanged) return;
    setState(() {
      _title.text = draft.title;
      _text.text = draft.text;
      // A new revision then shows when they save.
      _revision = draft.revision ?? _revision;
      _foundFrom = draft.at;
    });
  }

  List<ShelfField> get _values => [
    for (final field in _fields)
      if (field.text.text.trim().isNotEmpty)
        ShelfField(field.kind, field.text.text.trim()),
  ];

  bool get _hasText =>
      _title.text != (_base?.title ?? '') || _text.text != (_base?.text ?? '');

  bool get _hasChanged =>
      _hasText ||
      !listEquals(_values, _base?.fields ?? const []) ||
      !listEquals(
        [for (final file in _files) file.here?.id],
        [
          for (final file in _base?.files ?? const <SharedFile>[])
            if (!file.isGone) file.id,
        ],
      ) ||
      _audience.isPicked;

  void _changed() {
    setState(() {
      _problem = null;
      _isUnsent = false;
    });
    _keeping?.cancel();
    _keeping = Timer(const Duration(seconds: 1), () => unawaited(_keep()));
  }

  /// Keeps the text on this device. Addresses, passwords and files never go with it.
  Future<bool> _keep() async {
    _keeping?.cancel();
    // Whoever may not change the shelf any more keeps nothing of it.
    if (_isDone || !(_shelves.of(_serverId)?.canEdit ?? false)) return false;
    return _drafts.keep(
      widget.game,
      _sectionId,
      _hasText
          ? SectionDraft(
              title: _title.text,
              text: _text.text,
              revision: _revision,
              at: DateTime.now(),
            )
          : null,
    );
  }

  Future<void> _forget() {
    _keeping?.cancel();
    return _drafts.keep(widget.game, _sectionId, null);
  }

  Future<bool> _mayLeave() async {
    if (_isSaving) return false;
    if (!_hasChanged) {
      unawaited(_forget());
      return true;
    }
    final hasMore =
        _values.any((field) => !(_base?.fields.contains(field) ?? false)) ||
        _files.any((file) => file.added != null);
    final keeps = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Leave without saving?'),
        content: SizedBox(
          width: 420,
          child: Text(
            [
              if (_hasText)
                'Your text can wait on this device until you come back.',
              if (hasMore || !_hasText)
                _hasText
                    ? 'Addresses, passwords and files that you added are not '
                          'kept.'
                    : 'What you changed here is not kept.',
            ].join(' '),
            style: const TextStyle(fontSize: 16),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Keep writing'),
          ),
          if (_hasText)
            OutlinedButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Throw it away'),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(context, _hasText),
            child: Text(_hasText ? 'Keep my text' : 'Leave'),
          ),
        ],
      ),
    );
    if (keeps == null || !mounted) return false;
    if (keeps) {
      await _keep();
    } else {
      await _forget();
    }
    _isDone = true;
    return true;
  }

  void _close() {
    if (_shelves.openOn(_serverId)?.isWriting ?? false) {
      _shelves.open(_serverId, ShelfPlace(widget.game.id));
    }
  }

  /// The server drops it after a day if this fails.
  void _giveBack(OutgoingFile? file) {
    final id = file?.id;
    if (id == null) return;
    file!.id = null;
    unawaited(_session.api.cancelFile(id).onError<ApiException>((_, _) {}));
  }

  Future<void> _addFiles() async {
    final problems = await pickFiles(
      context,
      widget.picker,
      maxFileBytes: _session.server!.maxFileBytes!,
      noRoom: () => _files.length < mostShelfFiles
          ? null
          : 'A section can hold $mostShelfFiles files.',
      add: (file) {
        if (mounted) setState(() => _files.add((here: null, added: file)));
      },
    );
    if (mounted) setState(() => _fileProblems = problems);
  }

  Future<void> _addField(ShelfFieldKind kind) async {
    if (_audience.kind == AudienceKind.everyone && !_isLeftOpen) {
      if (_base == null && !_audience.isPicked) {
        // Nobody chose yet, so it starts closed.
        _audience.reset(const []);
      } else if (!await _askAboutOpen([kind])) {
        return;
      }
    }
    if (!mounted) return;
    final field = _Field(kind, '');
    setState(() => _fields.add(field));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) field.focus.requestFocus();
    });
  }

  /// Answers whether the person decided.
  Future<bool> _askAboutOpen(Iterable<ShelfFieldKind> adding) async {
    final staysOpen = await askAboutOpen(
      context,
      adding: adding,
      people: _audience.everyone,
    );
    if (staysOpen == null || !mounted) return false;
    if (staysOpen) {
      _isLeftOpen = true;
    } else {
      _audience.pick(AudienceKind.nobody);
    }
    return true;
  }

  Future<void> save() async {
    if (_isSaving) return;
    if (_title.text.trim().isEmpty) {
      setState(() => _problem = 'Give the section a title first.');
      return;
    }
    if (!_audience.isComplete) {
      setState(
        () => _problem =
            'Pick a role that can read this, or "Nobody else for now".',
      );
      return;
    }
    setState(() {
      _isSaving = true;
      _problem = null;
      _isUnsent = false;
    });
    try {
      while (await _trySave()) {}
    } on ApiException catch (error) {
      if (!mounted) return;
      if (error.isPassing) {
        final isKept = await _keep();
        if (!mounted) return;
        _isUnsent = true;
        _isKept = isKept && _hasText;
      } else {
        _problem = problemText(_session, error);
      }
    } on FileSystemException {
      _problem = 'A file could not be read. Is it still there?';
    }
    if (mounted) setState(() => _isSaving = false);
  }

  /// Answers whether to try it again, now that the person decided something.
  Future<bool> _trySave() async {
    final api = _session.api.shelf;
    final wasCounted = _audience.readers != null;
    final isSame = await _audience.count();
    if (!mounted) return false;
    if (_audience.problem case final problem?) throw problem;
    if (wasCounted && !isSame) {
      _problem =
          '${peopleText(_audience.readers?.length ?? 0)} can read this now. '
          'The number just changed. Look at it, then save again.';
      return false;
    }
    final fields = _values;
    final base = _base;
    final fresh = fields.where(
      (field) => !(base?.fields.contains(field) ?? false),
    );
    final opens = base == null || base.roleIds != null;
    if (_audience.kind == AudienceKind.everyone &&
        !_isLeftOpen &&
        (fresh.isNotEmpty || opens && fields.isNotEmpty)) {
      return _askAboutOpen((opens ? fields : fresh).map((field) => field.kind));
    }
    if (base != null &&
        !await askToClose(
          context,
          _session,
          title: base.title,
          audience: _audience,
          before: base.roleIds,
        )) {
      return false;
    }
    final fileIds = await _upload();
    if (!mounted) return false;
    final contents = SectionContents(
      title: _title.text.trim(),
      text: _text.text.trimRight(),
      fields: fields,
      fileIds: fileIds,
    );
    try {
      if (_isGone || base == null) {
        await api.addSection(
          widget.game.id,
          contents,
          roleIds: _audience.roleIds,
        );
      } else {
        await api.changeSection(
          base.id,
          revision: _revision!,
          contents: contents,
          roleIds: (_audience.roleIds,),
        );
      }
    } on ApiException catch (error) {
      if (error.problem != ApiProblem.conflict || base == null) rethrow;
      return _settle(base.id, error);
    }
    _isDone = true;
    await _forget();
    await _shelves.load(_serverId);
    if (mounted) _close();
    return false;
  }

  Future<List<String>> _upload() async {
    final ids = <String>[];
    for (final (:here, :added) in [..._files]) {
      if (here != null) {
        ids.add(here.id);
        continue;
      }
      if (added!.id == null || !added.isUploaded) {
        _giveBack(added);
        final id = added.id = await _session.api.shelf.announceFile(
          _serverId,
          name: added.name,
          size: added.size,
        );
        await _session.api.uploadFile(id, added.size, added.open());
        added.isUploaded = true;
      }
      ids.add(added.id!);
    }
    return ids;
  }

  Future<_Conflict?> _askWhich(String author) => showDialog<_Conflict>(
    context: context,
    builder: (context) => _ConflictDialog(
      author: author == 'you' ? 'You' : author,
      isOnDevice: author == 'you',
    ),
  );

  /// Someone else saved the section meanwhile. Answers whether to save again over that.
  Future<bool> _settle(String sectionId, ApiException error) async {
    final game = await _session.api.shelf.game(widget.game.id);
    if (!mounted) return false;
    final theirs = game.section(sectionId);
    // Something else was in the way, such as too many versions.
    if (theirs == null || theirs.revision == _revision) throw error;
    final author = shelfAuthor(_session, theirs.change);
    while (mounted) {
      final chosen = await _askWhich(author);
      if (!mounted) return false;
      switch (chosen) {
        case null:
          return false;
        case _Conflict.look:
          await showCallWindow<void>(
            context,
            _Theirs(session: _session, section: theirs),
          );
          if (!mounted) return false;
        case _Conflict.theirs:
          // What they wrote waits here, and comes back the next time that they edit it.
          await _keep();
          _isDone = true;
          await _shelves.load(_serverId);
          if (mounted) _close();
          return false;
        case _Conflict.mine:
          _base = theirs;
          _revision = theirs.revision;
          // Who can read it is theirs, unless the person chose that here.
          if (!_audience.isPicked) {
            _audience.reset(theirs.roleIds);
            await _audience.count();
            if (!mounted) return false;
          }
          return true;
      }
    }
    return false;
  }

  /// Whether someone deleted the section meanwhile.
  bool get _isGone {
    final id = _sectionId;
    final game = _shelves.game(widget.game.id);
    return id != null && game != null && game.section(id) == null;
  }

  bool get _hasPassword =>
      _fields.any((field) => field.kind == ShelfFieldKind.password);

  Widget _fieldRow(_Field field) {
    final isHidden =
        StreamerScope.hidesDetails(context) && !field.isShownAnyway;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      spacing: 8,
      children: [
        Expanded(
          child: LabelledField(
            label: field.kind.title,
            controller: field.text,
            focusNode: field.focus,
            isCode: true,
            isSecret: isHidden,
            isEnabled: !_isSaving,
            longest: longestShelfField,
            onChanged: (_) => _changed(),
            button: isHidden
                ? TextButton(
                    onPressed: () => setState(() => field.isShownAnyway = true),
                    child: const Text('Show anyway'),
                  )
                : null,
          ),
        ),
        IconButton(
          tooltip: 'Take out this ${field.kind.title.toLowerCase()}',
          onPressed: _isSaving
              ? null
              : () {
                  _fields.remove(field);
                  _changed();
                  WidgetsBinding.instance.addPostFrameCallback(
                    (_) => field.dispose(),
                  );
                },
          icon: const Icon(Icons.delete_outline),
        ),
      ],
    );
  }

  Widget _fileRow(_File file) {
    final name = file.here?.name ?? file.added!.pickedName;
    final size = file.here?.size ?? file.added!.size;
    return Row(
      spacing: 12,
      children: [
        Icon(Icons.insert_drive_file_outlined, color: context.palette.muted),
        Expanded(
          child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
        ),
        Muted(sizeText(size)),
        IconButton(
          tooltip: 'Take out $name',
          onPressed: _isSaving
              ? null
              : () {
                  _giveBack(file.added);
                  setState(() => _files = [..._files]..remove(file));
                },
          icon: const Icon(Icons.delete_outline),
        ),
      ],
    );
  }

  List<Widget> _form() => [
    if (_foundFrom case final at?)
      Note(
        icon: Icons.history,
        title: 'Your text from ${shelfTimeWithin(context, at)} is back.',
        text: 'It was not saved. Addresses, passwords and files are not in it.',
        action: OutlinedButton(
          onPressed: () {
            setState(() {
              _title.text = _base?.title ?? '';
              _text.text = _base?.text ?? '';
              _revision = _base?.revision;
              _foundFrom = null;
            });
            unawaited(_forget());
          },
          child: const Text('Throw it away'),
        ),
      ),
    if (_isGone)
      const Note(
        icon: Icons.info_outline,
        title: 'This section was deleted meanwhile.',
        text: 'Saving puts your text into a new one.',
      ),
    LabelledField(
      label: 'Title',
      controller: _title,
      isEnabled: !_isSaving,
      autofocus: _base == null,
      longest: longestShelfTitle,
      onChanged: (_) => _changed(),
    ),
    ShelfTextField(
      controller: _text,
      focus: _textFocus,
      onChanged: _changed,
      onFiles: _isSaving || _session.server?.maxFileBytes == null
          ? null
          : () => unawaited(_addFiles()),
    ),
    for (final file in _files) _fileRow(file),
    for (final problem in _fileProblems)
      Note(
        text: problem,
        action: IconButton(
          tooltip: 'Close',
          onPressed: () => setState(
            () => _fileProblems = [..._fileProblems]..remove(problem),
          ),
          icon: const Icon(Icons.close),
        ),
      ),
    for (final field in _fields)
      KeyedSubtree(key: ObjectKey(field), child: _fieldRow(field)),
    if (_fields.length < mostShelfFields)
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final kind in ShelfFieldKind.values)
            OutlinedButton.icon(
              onPressed: _isSaving ? null : () => unawaited(_addField(kind)),
              icon: const Icon(Icons.add, size: 20),
              label: Text('Add ${kind.words}'),
            ),
        ],
      ),
    if (_problem case final problem?) Problem(problem),
    if (_isUnsent)
      Note(
        title: 'Not saved yet.',
        text: _isKept
            ? "Null9 can't reach the server. Your text is kept on this device."
            : "Null9 can't reach the server. Leave this page open until it "
                  'works.',
        action: OutlinedButton(
          onPressed: () => unawaited(save()),
          child: const Text('Try again'),
        ),
      ),
  ];

  List<Widget> _buttons() => [
    OutlinedButton(
      onPressed: _isSaving ? null : () => unawaited(_shelves.back(_serverId)),
      child: const Text('Cancel'),
    ),
    FilledButton(
      onPressed: _isSaving || !widget.isConnected
          ? null
          : () => unawaited(save()),
      child: Text(_isSaving ? 'Saving…' : 'Save'),
    ),
  ];

  /// What a phone shows above the buttons. It stays there while someone types.
  Widget _readersLine() => ListenableBuilder(
    listenable: _audience,
    builder: (context, _) {
      final palette = context.palette;
      return InkWell(
        onTap: () => unawaited(
          showCallWindow<void>(
            context,
            CallWindow(
              title: 'Who can read this',
              actions: [
                FilledButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Done'),
                ),
              ],
              children: [
                AudiencePicker(
                  session: _session,
                  audience: _audience,
                  hasPassword: _hasPassword,
                ),
              ],
            ),
          ),
        ),
        child: MergeSemantics(
          child: Semantics(
            button: true,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                spacing: 12,
                children: [
                  Icon(
                    _audience.kind == AudienceKind.everyone
                        ? Icons.people_outline
                        : Icons.lock_outline,
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          switch (_audience.readers) {
                            final readers? when _audience.isComplete =>
                              '${peopleText(readers.length)} can read this',
                            _ => 'Who can read this',
                          },
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          audienceText(_session, _audience),
                          style: TextStyle(fontSize: 14, color: palette.muted),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return LayoutBuilder(
      builder: (context, box) {
        final room = MediaQuery.textScalerOf(context).scale(1);
        final form = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: _form(),
        );
        if (box.maxWidth < 720 * room) {
          return Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  padding: palette.page(top: 12),
                  child: form,
                ),
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: palette.line)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _readersLine(),
                    Row(
                      spacing: 10,
                      children: [
                        for (final button in _buttons())
                          Expanded(child: button),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          );
        }
        return SingleChildScrollView(
          padding: palette.page(top: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 16,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 20,
                  children: [
                    form,
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      alignment: WrapAlignment.end,
                      children: _buttons(),
                    ),
                  ],
                ),
              ),
              SizedBox(
                width: 330 * (room > 1 ? room.clamp(1, 1.3) : 1),
                child: ShelfCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 8,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(
                          'Who can read this',
                          style: palette.heading(18),
                        ),
                      ),
                      AudiencePicker(
                        session: _session,
                        audience: _audience,
                        hasPassword: _hasPassword,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ConflictDialog extends StatelessWidget {
  const _ConflictDialog({required this.author, required this.isOnDevice});

  final String author;

  /// Whether it was the same person, on another device.
  final bool isOnDevice;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      isOnDevice
          ? 'You changed this somewhere else meanwhile'
          : '$author changed this while you were writing',
    ),
    content: const SizedBox(
      width: 460,
      child: Text(
        'Both texts are kept. If you save yours, the other one is under '
        '"Earlier versions". If not, yours waits on this device, without '
        'addresses, passwords and files.',
        style: TextStyle(fontSize: 16),
      ),
    ),
    actions: [
      OutlinedButton(
        onPressed: () => Navigator.pop(context, _Conflict.look),
        child: Text(isOnDevice ? 'Look at that one' : 'Look at theirs'),
      ),
      OutlinedButton(
        onPressed: () => Navigator.pop(context, _Conflict.theirs),
        child: Text(isOnDevice ? 'Keep that one' : 'Keep theirs'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _Conflict.mine),
        child: Text(isOnDevice ? 'Save this one' : 'Save mine'),
      ),
    ],
  );
}

/// What someone else saved meanwhile.
class _Theirs extends StatefulWidget {
  const _Theirs({required this.session, required this.section});

  final Session session;
  final ShelfSection section;

  @override
  State<_Theirs> createState() => _TheirsState();
}

class _TheirsState extends State<_Theirs> {
  final _uncovered = Uncovered();

  @override
  void dispose() {
    _uncovered.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final section = widget.section;
    return CallWindow(
      title: section.title,
      width: 560,
      close: 'Close',
      children: [
        SectionBody(
          session: widget.session,
          place: section.id,
          text: section.text,
          fields: section.fields,
          files: section.files,
          uncovered: _uncovered,
          author: section.change.byName,
        ),
      ],
    );
  }
}
