import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../files/attach_files.dart';
import '../files/file_list.dart' show sizeText;
import '../files/file_picker.dart';
import '../permissions/models.dart' show Role;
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
import 'section_work.dart';
import 'shelf.dart';
import 'shelf_parts.dart';
import 'shelf_words.dart';
import 'shelves.dart';
import 'text_tools.dart';

enum _Conflict { look, theirs, mine }

/// The page where someone writes a section.
class SectionEditor extends StatefulWidget {
  const SectionEditor({
    super.key,
    required this.session,
    required this.game,
    required this.sectionId,
    required this.isConnected,
    this.picker = const SystemFilePicker(),
  });

  final Session session;
  final ShelfGame game;

  /// Null for a new one. Someone may have deleted it meanwhile.
  final String? sectionId;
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
  late final SectionWork _work;
  final _textFocus = FocusNode();
  Timer? _keeping;
  bool? _isStreaming;

  @override
  void initState() {
    super.initState();
    final works = _session.sectionWorks;
    final isBegun = works.has(widget.game, widget.sectionId);
    _work = works.enter(_session, widget.game, widget.sectionId)
      ..addListener(_rebuild);
    _shelves.mayLeave = _mayLeave;
    if (!isBegun) unawaited(_findDraft());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isStreaming = StreamerScope.hidesDetails(context);
    if (isStreaming == _isStreaming) return;
    _isStreaming = isStreaming;
    for (final field in _work.fields) {
      field.isShownAnyway = false;
    }
  }

  void _rebuild() => setState(() {});

  @override
  void dispose() {
    if (_shelves.mayLeave == _mayLeave) _shelves.mayLeave = null;
    if (_keeping?.isActive ?? false) unawaited(_keep());
    _textFocus.dispose();
    _work.removeListener(_rebuild);
    _session.sectionWorks.leave(_work);
    super.dispose();
  }

  Future<void> _findDraft() async {
    final draft = await _drafts.find(widget.game, _work.sectionId);
    // Someone may have typed already.
    if (draft == null || !mounted || _work.hasChanged) return;
    _work.update(() {
      _work.title.text = draft.title;
      _work.text.text = draft.text;
      // A new revision then shows when they save.
      _work.revision = draft.revision ?? _work.revision;
      _work.foundFrom = draft.at;
      if (draft.began case (final roleIds,)) _work.began = roleIds;
      if (draft.readers case (final roleIds,)) _work.audience.restore(roleIds);
    });
  }

  void _changed() {
    _work.update(() {
      _work.problem = null;
      _work.isUnsent = false;
    });
    _keeping?.cancel();
    _keeping = Timer(const Duration(seconds: 1), () => unawaited(_keep()));
  }

  /// Keeps the text on this device, and who the person chose for it. Addresses, passwords and
  /// files never go with it. Answers whether it is there.
  Future<bool> _keep() async {
    _keeping?.cancel();
    if (_work.isDone) return false;
    final audience = _work.audience;
    return _drafts.keep(
      widget.game,
      _work.sectionId,
      _work.hasText
          ? SectionDraft(
              title: _work.title.text,
              text: _work.text.text,
              revision: _work.revision,
              at: DateTime.now(),
              began: _work.base == null ? null : (_work.began,),
              // A new one can be closed without a choice, for what was added to it.
              readers:
                  audience.isPicked ||
                      _work.base == null && audience.roleIds != null
                  ? (audience.roleIds,)
                  : null,
            )
          : null,
    );
  }

  Future<void> _forget() {
    _keeping?.cancel();
    return _drafts.keep(widget.game, _work.sectionId, null);
  }

  Future<bool> _mayLeave() async {
    if (_work.isSaving) return false;
    if (!_work.hasChanged) {
      unawaited(_forget());
      return true;
    }
    final hasMore =
        _work.values.any(
          (field) => !(_work.base?.fields.contains(field) ?? false),
        ) ||
        _work.files.any((file) => file.added != null);
    final keeps = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Leave without saving?'),
        content: SizedBox(
          width: 420,
          child: Text(
            [
              if (_work.hasText)
                'Your text can wait on this device until you come back.',
              if (hasMore || !_work.hasText)
                _work.hasText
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
          if (_work.hasText)
            OutlinedButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Throw it away'),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(context, _work.hasText),
            child: Text(_work.hasText ? 'Keep my text' : 'Leave'),
          ),
        ],
      ),
    );
    if (keeps == null || !mounted) return false;
    if (keeps) {
      if (!await _keep()) {
        _sayNotKept();
        return false;
      }
    } else {
      await _forget();
    }
    _session.sectionWorks.end(_work);
    return true;
  }

  void _sayNotKept() => _work.update(
    () => _work.problem =
        'This device could not keep your text. Save it, or throw it away.',
  );

  void _close() {
    // The person may be somewhere else by now.
    if (_shelves.openOn(_serverId)
        case ShelfPlace(:final gameId, :final sectionId, isWriting: true)
        when gameId == widget.game.id && sectionId == widget.sectionId) {
      _shelves.open(_serverId, ShelfPlace(widget.game.id));
    }
  }

  Future<void> _addFiles() async {
    final problems = await pickFiles(
      context,
      widget.picker,
      maxFileBytes: _session.server!.maxFileBytes!,
      noRoom: () => _work.files.length < mostShelfFiles
          ? null
          : 'A section can hold $mostShelfFiles files.',
      add: (file) {
        if (_work.isDone) return;
        _work.update(() => _work.files.add((here: null, added: file)));
      },
    );
    _work.update(() => _work.fileProblems = problems);
  }

  Future<void> _addField(ShelfFieldKind kind) async {
    if (_work.audience.kind == AudienceKind.everyone &&
        !_work.leftOpen.contains(kind)) {
      if (_work.base == null && !_work.audience.isPicked) {
        // Nobody chose yet, so it starts closed.
        _work.audience.reset(const []);
      } else if (!await _askAboutOpen([kind])) {
        return;
      }
    }
    if (!mounted) return;
    final field = WorkField(kind, '');
    _work.update(() => _work.fields.add(field));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) field.focus.requestFocus();
    });
  }

  /// Answers whether the person decided.
  Future<bool> _askAboutOpen(Iterable<ShelfFieldKind> adding) async {
    final staysOpen = await askAboutOpen(
      context,
      adding: adding,
      people: _work.audience.everyone,
    );
    if (staysOpen == null || !mounted) return false;
    if (staysOpen) {
      _work.leftOpen.addAll(adding);
    } else {
      _work.audience.close();
    }
    return true;
  }

  Future<void> save() async {
    if (_work.isSaving) return;
    if (_work.title.text.trim().isEmpty) {
      _work.update(() => _work.problem = 'Give the section a title first.');
      return;
    }
    if (!_work.audience.isComplete) {
      _work.update(
        () => _work.problem =
            'Pick a role that can read this, or "Nobody else for now".',
      );
      return;
    }
    _work.update(() {
      _work.isSaving = true;
      _work.problem = null;
      _work.isUnsent = false;
      _work.audience.isLocked = true;
    });
    try {
      while (await _trySave()) {}
    } on ApiException catch (error) {
      if (error.isPassing) {
        final isKept = await _keep();
        _work.isUnsent = true;
        _work.isKept = isKept && _work.hasText;
      } else {
        _work.problem = problemText(_session, error);
      }
    } on FileSystemException {
      _work.problem = 'A file could not be read. Is it still there?';
    }
    _work.update(() {
      _work.isSaving = false;
      _work.audience.isLocked = false;
    });
    // Nobody looks at it any more, and nothing is left to save.
    if (!mounted && !_work.isDone && !_work.hasChanged) {
      _session.sectionWorks.end(_work);
    }
  }

  /// Answers whether to try it again, now that the person decided something.
  Future<bool> _trySave() async {
    final api = _session.api.shelf;
    // What is asked about below is what is sent.
    final roleIds = _work.audience.roleIds;
    final wasCounted = _work.audience.readers != null;
    final isSame = await _work.audience.count();
    if (_work.isDone) return false;
    if (_work.audience.problem case final problem?) throw problem;
    if (wasCounted && !isSame) {
      _work.problem =
          '${peopleText(_work.audience.readers?.length ?? 0)} can read this now. '
          'The number just changed. Look at it, then save again.';
      return false;
    }
    final fields = _work.values;
    final base = _work.base;
    final fresh = fields.where(
      (field) => !(base?.fields.contains(field) ?? false),
    );
    final opens = base == null || base.roleIds != null;
    final unasked = {
      if (_work.audience.kind == AudienceKind.everyone)
        for (final field in opens ? fields : fresh) field.kind,
    }.difference(_work.leftOpen);
    // Without the page there is nobody to ask. It waits for them as it is.
    if (!mounted) return false;
    if (unasked.isNotEmpty) return _askAboutOpen(unasked);
    if (base != null &&
        !await askToClose(
          context,
          _session,
          title: base.title,
          audience: _work.audience,
          before: base.roleIds,
        )) {
      return false;
    }
    final title = _work.title.text.trim();
    final text = _work.text.text.trimRight();
    final fileIds = await _upload();
    if (_work.isDone) return false;
    final contents = SectionContents(
      title: title,
      text: text,
      fields: fields,
      fileIds: fileIds,
    );
    try {
      if (_isGone || base == null) {
        await api.addSection(widget.game.id, contents, roleIds: roleIds);
      } else {
        await api.changeSection(
          base.id,
          revision: _work.revision!,
          contents: contents,
          roleIds: (roleIds,),
        );
      }
    } on ApiException catch (error) {
      if (error.problem != ApiProblem.conflict || base == null) rethrow;
      return _settle(base.id, error);
    }
    _session.sectionWorks.end(_work, isSaved: true);
    await _forget();
    await _shelves.load(_serverId);
    _close();
    return false;
  }

  Future<List<String>> _upload() async {
    final ids = <String>[];
    for (final (:here, :added) in [..._work.files]) {
      if (here != null) {
        // Files of a section that was deleted can't go into another one.
        if (!_isGone) ids.add(here.id);
        continue;
      }
      if (added!.id == null || !added.isUploaded) {
        _work.giveBack(added);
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
    if (theirs == null || theirs.revision == _work.revision) throw error;
    final author = shelfAuthor(_session, theirs.change);
    while (mounted) {
      final chosen = await _askWhich(author);
      if (!mounted) return false;
      switch (chosen) {
        case null:
          return false;
        case _Conflict.look:
          await showShelfWindow(
            context,
            _session,
            _serverId,
            _Theirs(session: _session, section: theirs),
          );
          if (!mounted) return false;
        case _Conflict.theirs:
          // What they wrote waits here, and comes back the next time that they edit it.
          if (_work.hasText && !await _keep()) {
            _sayNotKept();
            return false;
          }
          _session.sectionWorks.end(_work);
          await _shelves.load(_serverId);
          if (mounted) _close();
          return false;
        case _Conflict.mine:
          // Who can read it is theirs, unless the person chose that here.
          final isOpener =
              !_work.audience.isPicked && await _isOpener(theirs.roleIds);
          if (_work.isDone) return false;
          _work.base = theirs;
          _work.revision = theirs.revision;
          _work.began = theirs.roleIds;
          if (!isOpener) return true;
          final count = _work.audience.readers?.length ?? 0;
          _work.problem =
              '${author == 'you' ? 'You' : author} opened this section to '
              'more people meanwhile. ${peopleText(count)} can read it now. '
              'Choose who can read your text, then save again.';
          return false;
      }
    }
    return false;
  }

  /// Takes over who can read the section now. Answers whether that is someone who could not when
  /// the person began to write.
  Future<bool> _isOpener(List<String>? roleIds) async {
    final there = {
      for (final role in _session.server?.roles ?? const <Role>[]) role.id,
    };
    final before = await _session.api.shelf.readers(
      _serverId,
      roleIds: _work.began?.where(there.contains).toList(),
      gameId: widget.game.id,
    );
    if (_work.isDone) return false;
    final audience = _work.audience..reset(roleIds);
    await audience.count();
    if (audience.problem case final problem?) throw problem;
    return (audience.readers ?? const {}).difference({...before}).isNotEmpty;
  }

  /// Whether someone deleted the section meanwhile.
  bool get _isGone {
    final id = _work.sectionId;
    final game = _shelves.game(widget.game.id);
    return id != null && game != null && game.section(id) == null;
  }

  bool get _hasPassword =>
      _work.fields.any((field) => field.kind == ShelfFieldKind.password);

  Widget _fieldRow(WorkField field) {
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
            isEnabled: !_work.isSaving,
            longest: longestShelfField,
            onChanged: (_) => _changed(),
            button: isHidden
                ? TextButton(
                    onPressed: () =>
                        _work.update(() => field.isShownAnyway = true),
                    child: const Text('Show anyway'),
                  )
                : null,
          ),
        ),
        IconButton(
          tooltip: 'Take out this ${field.kind.title.toLowerCase()}',
          onPressed: _work.isSaving
              ? null
              : () {
                  _work.fields.remove(field);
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

  Widget _fileRow(WorkFile file) {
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
          onPressed: _work.isSaving
              ? null
              : () {
                  _work.giveBack(file.added);
                  _work.update(
                    () => _work.files = [..._work.files]..remove(file),
                  );
                },
          icon: const Icon(Icons.delete_outline),
        ),
      ],
    );
  }

  List<Widget> _form() => [
    if (_work.foundFrom case final at?)
      Note(
        icon: Icons.history,
        title: 'Your text from ${shelfTimeWithin(context, at)} is back.',
        text: 'It was not saved. Addresses, passwords and files are not in it.',
        action: OutlinedButton(
          onPressed: () {
            _work.update(() {
              _work.title.text = _work.base?.title ?? '';
              _work.text.text = _work.base?.text ?? '';
              _work.revision = _work.base?.revision;
              _work.began = _work.base?.roleIds;
              _work.foundFrom = null;
              _work.audience.reset(_work.base?.roleIds);
            });
            unawaited(_forget());
          },
          child: const Text('Throw it away'),
        ),
      ),
    if (_isGone)
      Note(
        icon: Icons.info_outline,
        title: 'This section was deleted meanwhile.',
        text: _work.files.any((file) => file.here != null)
            ? "Saving puts your text into a new one. Its files can't come "
                  'along, so add them again.'
            : 'Saving puts your text into a new one.',
      ),
    LabelledField(
      label: 'Title',
      controller: _work.title,
      isEnabled: !_work.isSaving,
      autofocus: _work.base == null,
      longest: longestShelfTitle,
      onChanged: (_) => _changed(),
    ),
    ShelfTextField(
      controller: _work.text,
      focus: _textFocus,
      onChanged: _changed,
      isEnabled: !_work.isSaving,
      onFiles: _work.isSaving || _session.server?.maxFileBytes == null
          ? null
          : () => unawaited(_addFiles()),
    ),
    for (final file in _work.files)
      if (file.here == null || !_isGone) _fileRow(file),
    for (final problem in _work.fileProblems)
      Note(
        text: problem,
        action: IconButton(
          tooltip: 'Close',
          onPressed: () => _work.update(
            () => _work.fileProblems = [..._work.fileProblems]..remove(problem),
          ),
          icon: const Icon(Icons.close),
        ),
      ),
    for (final field in _work.fields)
      KeyedSubtree(key: ObjectKey(field), child: _fieldRow(field)),
    if (_work.fields.length < mostShelfFields)
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final kind in ShelfFieldKind.values)
            OutlinedButton.icon(
              onPressed: _work.isSaving
                  ? null
                  : () => unawaited(_addField(kind)),
              icon: const Icon(Icons.add, size: 20),
              label: Text('Add ${kind.words}'),
            ),
        ],
      ),
    if (_work.problem case final problem?) Problem(problem),
    if (_work.isUnsent)
      Note(
        title: 'Not saved yet.',
        text: _work.isKept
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
      onPressed: _work.isSaving
          ? null
          : () => unawaited(_shelves.back(_serverId)),
      child: const Text('Cancel'),
    ),
    FilledButton(
      onPressed: _work.isSaving || !widget.isConnected
          ? null
          : () => unawaited(save()),
      child: Text(_work.isSaving ? 'Saving…' : 'Save'),
    ),
  ];

  /// What a phone shows above the buttons. It stays there while someone types.
  Widget _readersLine() => ListenableBuilder(
    listenable: _work.audience,
    builder: (context, _) {
      final palette = context.palette;
      return InkWell(
        onTap: () => unawaited(
          showShelfWindow(
            context,
            _session,
            _serverId,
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
                  audience: _work.audience,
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
                    _work.audience.kind == AudienceKind.everyone
                        ? Icons.people_outline
                        : Icons.lock_outline,
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          switch (_work.audience.readers) {
                            final readers? when _work.audience.isComplete =>
                              '${peopleText(readers.length)} can read this',
                            _ => 'Who can read this',
                          },
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          audienceText(_session, _work.audience),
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
                        audience: _work.audience,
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
  void didChangeDependencies() {
    super.didChangeDependencies();
    _uncovered.isStreaming = StreamerScope.hidesDetails(context);
  }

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
