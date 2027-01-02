import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../files/file_picker.dart';
import '../files/image_check.dart' show maxImageBytes;
import '../permissions/parts.dart' show Loaded, Muted, problemText;
import '../profiles/make_picture.dart' show PictureProblem;
import '../screens/call_places.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'audience.dart';
import 'shelf.dart';
import 'shelf_picture.dart';
import 'shelf_words.dart';
import 'shelves.dart';

const _changedMeanwhile =
    'Someone else changed this just now. Close this and look at it again '
    'first.';

/// Has the person choose who can read a section or see a game.
class AudienceWindow extends StatefulWidget {
  const AudienceWindow.ofGame({
    super.key,
    required this.session,
    required this.game,
  }) : section = null;

  const AudienceWindow.ofSection({
    super.key,
    required this.session,
    required this.game,
    required ShelfSection this.section,
  });

  final Session session;
  final ShelfGame game;

  /// Null for the game itself.
  final ShelfSection? section;

  @override
  State<AudienceWindow> createState() => _AudienceWindowState();
}

class _AudienceWindowState extends State<AudienceWindow> {
  late final List<String>? _before = widget.section == null
      ? widget.game.roleIds
      : widget.section!.roleIds;
  late final _audience = Audience(
    widget.session,
    widget.game.serverId,
    _before,
    game: widget.section == null ? null : widget.game,
  );
  bool _isBusy = false;
  String? _problem;

  @override
  void dispose() {
    _audience.dispose();
    super.dispose();
  }

  /// The addresses and passwords that everyone can read once this is open to them. In a game
  /// those are in the sections without roles of their own.
  Iterable<ShelfField> get _opening {
    if (widget.section case final section?) return section.fields;
    final game = widget.session.shelves.game(widget.game.id) ?? widget.game;
    return [
      for (final section in game.sections)
        if (section.roleIds == null) ...section.fields,
    ];
  }

  Future<void> _save() async {
    final ShelfGame(:serverId, id: gameId, :name, :revision) = widget.game;
    final section = widget.section;
    final shelves = widget.session.shelves;
    final api = widget.session.api.shelf;
    setState(() {
      _isBusy = true;
      _problem = null;
      _audience.isLocked = true;
    });
    // What is asked about below is what is sent.
    final roleIds = (_audience.roleIds,);
    try {
      final isSame = await _audience.count();
      if (!mounted) return;
      if (!isSame) {
        _problem = _audience.problem == null
            ? 'The people who can read it just changed. Look at the number '
                  'again, then save.'
            : _audience.problem!.message;
        return;
      }
      final goesOn = await askToClose(
        context,
        widget.session,
        title: section?.title ?? name,
        audience: _audience,
        before: _before,
      );
      if (!goesOn || !mounted) return;
      if (_before != null && _audience.kind == AudienceKind.everyone) {
        final isOpened = await askToOpen(
          context,
          title: section?.title ?? name,
          holding: _opening.map((field) => field.kind),
          people: _audience.readers?.length ?? 0,
        );
        if (!isOpened) return;
      }
      if (section == null) {
        await api.changeGame(gameId, revision: revision, roleIds: roleIds);
      } else {
        await api.changeSection(
          section.id,
          revision: section.revision,
          roleIds: roleIds,
        );
      }
      await shelves.load(serverId);
      if (mounted) Navigator.pop(context);
    } on ApiException catch (error) {
      _problem = error.problem == ApiProblem.conflict
          ? _changedMeanwhile
          : problemText(widget.session, error);
    } finally {
      _audience.isLocked = false;
      if (mounted) setState(() => _isBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _audience,
    builder: (context, _) => CallWindow(
      title: switch (widget.section) {
        null => 'Who can see ${widget.game.name}',
        final section => 'Who can read "${section.title}"',
      },
      close: 'Cancel',
      actions: [
        FilledButton(
          onPressed:
              _isBusy ||
                  !_audience.isComplete ||
                  _audience.readers == null && _audience.problem == null ||
                  listEquals(
                        [...?_audience.roleIds]..sort(),
                        [...?_before]..sort(),
                      ) &&
                      (_audience.roleIds == null) == (_before == null)
              ? null
              : () => unawaited(_save()),
          child: const Text('Save'),
        ),
      ],
      children: [
        AudiencePicker(
          session: widget.session,
          audience: _audience,
          hasPassword:
              (widget.section == null
                      ? [
                          for (final section in widget.game.sections)
                            ...section.fields,
                        ]
                      : widget.section!.fields)
                  .any((field) => field.kind == ShelfFieldKind.password),
        ),
        if (_problem case final problem?) Problem(problem),
      ],
    ),
  );
}

/// Puts a new game on the shelf, or changes the name and the picture of one.
class GameWindow extends StatefulWidget {
  const GameWindow({
    super.key,
    required this.session,
    required this.serverId,
    this.game,
    this.picker = const SystemFilePicker(),
  });

  final Session session;
  final String serverId;

  /// Null for a new one.
  final ShelfGame? game;
  final FilePicker picker;

  @override
  State<GameWindow> createState() => _GameWindowState();
}

class _GameWindowState extends State<GameWindow> {
  late final _name = TextEditingController(text: widget.game?.name);
  late final _audience = widget.game == null
      ? Audience(widget.session, widget.serverId, null)
      : null;

  /// A new picture that was chosen here.
  Uint8List? _picture;

  /// Whether the picture that it has goes.
  bool _isPictureGone = false;
  bool _isBusy = false;
  String? _problem;

  /// The game, once the server has it. A second try then only sends the picture.
  String? _added;

  /// The name that the server took, when something after it went wrong.
  String? _renamed;

  @override
  void dispose() {
    _name.dispose();
    _audience?.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      final file = (await widget.picker.pick()).firstOrNull;
      if (file != null) {
        if (file.size > maxImageBytes) throw PictureProblem.tooLarge;
        final bytes = BytesBuilder(copy: false);
        await file.read(null).forEach(bytes.add);
        _picture = await makeShelfPicture(bytes.takeBytes());
        _isPictureGone = false;
      }
    } on PictureProblem catch (error) {
      _problem = error.message;
    } on FileSystemException {
      _problem = 'That file could not be read.';
    }
    if (mounted) setState(() => _isBusy = false);
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _problem = 'Type the name of the game first.');
      return;
    }
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    final api = widget.session.api.shelf;
    final shelves = widget.session.shelves;
    final game = widget.game;
    // Only the name can be in the way of someone else's change.
    var isNamed = false;
    try {
      if (game == null) {
        _added ??= await api.addGame(
          widget.serverId,
          name: name,
          roleIds: _audience!.roleIds,
        );
      } else if (name != (_renamed ?? game.name)) {
        final revision = _renamed == null
            ? game.revision
            : (await api.game(game.id)).revision;
        await api.changeGame(game.id, revision: revision, name: name);
        _renamed = name;
      }
      isNamed = true;
      final id = game?.id ?? _added!;
      if (_picture case final picture?) {
        await api.setPicture(id, picture);
      } else if (_isPictureGone) {
        await api.removePicture(id);
      }
      if (game == null) {
        shelves.open(widget.serverId, ShelfPlace(id));
      }
      await shelves.load(widget.serverId);
      if (mounted) Navigator.pop(context);
      return;
    } on ApiException catch (error) {
      _problem =
          error.problem == ApiProblem.conflict && !isNamed && game != null
          ? _changedMeanwhile
          : problemText(widget.session, error);
      if (_added != null) {
        _problem = 'The game is on the shelf, but not its picture. $_problem';
        unawaited(shelves.load(widget.serverId));
      } else if (_renamed != null && isNamed) {
        _problem = 'The name is saved, but not the picture. $_problem';
        unawaited(shelves.load(widget.serverId));
      }
    }
    if (mounted) setState(() => _isBusy = false);
  }

  @override
  Widget build(BuildContext context) {
    final game = widget.game;
    final old = _isPictureGone ? null : game?.picture;
    final hasPicture = _picture != null || old != null;
    final audience = _audience;
    return CallWindow(
      title: game == null ? 'Add a game' : 'Name and picture',
      close: 'Cancel',
      actions: [
        ListenableBuilder(
          listenable: audience ?? _name,
          builder: (context, _) => FilledButton(
            onPressed: _isBusy || !(audience?.isComplete ?? true)
                ? null
                : () => unawaited(_save()),
            child: Text(game == null ? 'Add it' : 'Save'),
          ),
        ),
      ],
      children: [
        LabelledField(
          label: 'Game',
          controller: _name,
          autofocus: true,
          isEnabled: _added == null,
          longest: longestShelfTitle,
          onChanged: (_) => setState(() => _problem = null),
        ),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (_picture case final picture?)
              ClipRRect(
                borderRadius: context.palette.corners,
                child: Image.memory(
                  picture,
                  width: 92,
                  height: 92 / shelfPictureShape,
                  fit: BoxFit.cover,
                  semanticLabel: 'The picture that you chose',
                ),
              )
            else
              ShelfPicture(
                name: _name.text.trim(),
                picture: old,
                width: 92,
                letterSize: 24,
              ),
            OutlinedButton.icon(
              onPressed: _isBusy ? null : () => unawaited(_pick()),
              icon: const Icon(Icons.image_outlined, size: 20),
              label: Text(hasPicture ? 'Other picture…' : 'Add a picture…'),
            ),
            if (hasPicture)
              TextButton(
                onPressed: _isBusy
                    ? null
                    : () => setState(() {
                        _picture = null;
                        _isPictureGone = true;
                      }),
                child: const Text('No picture'),
              ),
          ],
        ),
        if (audience != null && _added == null) ...[
          Semantics(
            header: true,
            child: const Text('Who can see it', style: TextStyle(fontSize: 15)),
          ),
          AudiencePicker(session: widget.session, audience: audience),
        ],
        if (_problem case final problem?) Problem(problem),
      ],
    );
  }
}

/// The games and sections that were taken off in the last 30 days.
class TakenOffWindow extends StatefulWidget {
  const TakenOffWindow({
    super.key,
    required this.session,
    required this.serverId,
  });

  final Session session;
  final String serverId;

  @override
  State<TakenOffWindow> createState() => _TakenOffWindowState();
}

class _TakenOffWindowState extends State<TakenOffWindow> {
  String? _problem;
  String? _busy;
  int _changes = 0;

  Future<void> _restore(TakenOff one, {required bool isGame}) async {
    final api = widget.session.api.shelf;
    setState(() {
      _busy = one.id;
      _problem = null;
    });
    try {
      await (isGame ? api.restoreGame(one.id) : api.restoreSection(one.id));
      _changes++;
      await widget.session.shelves.load(widget.serverId);
    } on ApiException catch (error) {
      _problem = problemText(widget.session, error);
    }
    if (mounted) setState(() => _busy = null);
  }

  Widget _row(TakenOff one, {required bool isGame}) {
    final by = switch (one.by) {
      null => 'by someone whose account is gone',
      final id when id == widget.session.account.id => 'by you',
      final id => 'by ${widget.session.nameOf(id)}',
    };
    return Row(
      spacing: 12,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isGame ? one.name : '${one.name}, of ${one.gameName}',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Muted('${shelfTime(context, one.at)}, $by'),
            ],
          ),
        ),
        OutlinedButton(
          onPressed: _busy != null
              ? null
              : () => unawaited(_restore(one, isGame: isGame)),
          child: const Text('Bring it back'),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => CallWindow(
    title: 'Recently taken off',
    width: 510,
    close: 'Close',
    children: [
      const Muted(
        'Games and sections can come back for 30 days, for the same people as '
        'before. A game comes back with its sections.',
      ),
      Loaded<AllTakenOff>(
        load: () => widget.session.api.shelf.takenOff(widget.serverId),
        version: _changes,
        builder: (context, all, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            if (all.games.isEmpty && all.sections.isEmpty)
              const Text('Nothing was taken off.'),
            for (final game in all.games) _row(game, isGame: true),
            for (final section in all.sections) _row(section, isGame: false),
          ],
        ),
      ),
      if (_problem case final problem?) Problem(problem),
    ],
  );
}
