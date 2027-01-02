import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../files/file_list.dart' show sizeText;
import '../game_shelf/audience.dart';
import '../game_shelf/shelf.dart';
import '../game_shelf/shelf_words.dart';
import '../permissions/names.dart' show listed;
import '../permissions/parts.dart'
    show ActionDialog, Loaded, Muted, problemText;
import '../screens/call_places.dart';
import '../screens/menu_parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'pack_save.dart';
import 'save_exception.dart';
import 'save_names.dart';
import 'unpack_save.dart' show realWorldFolder;
import 'world.dart';
import 'world_transfers.dart';
import 'world_words.dart';
import 'worlds_card.dart' show WorksOnComputers;

const _wrongFolder =
    'Pick the folder of this one world. Everything in it goes to the server '
    'when you give it back.';

/// Takes [world], and asks first if the person has not done that here, or the newest save is
/// from someone new.
Future<void> takeWorld(
  BuildContext context,
  Session session, {
  required World world,
  required WorldTransfers transfers,
}) async {
  final folder = transfers.folderOf(world.id);
  if (folder != null &&
      world.released == null &&
      transfers.trusts(world) &&
      await _mayUse(transfers, folder)) {
    return transfers.take(world, folder);
  }
  if (!context.mounted) return;
  await showCallWindow<void>(
    context,
    TakeWindow(session: session, world: world, transfers: transfers),
  );
}

/// Opens the window that gives a world back, or keeps what is in its folder as a copy.
void giveWorldBack(
  BuildContext context,
  Session session, {
  required String worldId,
  required String name,
  required WorldTransfers transfers,
  bool isCopy = false,
}) => unawaited(
  showCallWindow<void>(
    context,
    GiveWindow(
      session: session,
      worldId: worldId,
      name: name,
      transfers: transfers,
      isCopy: isCopy,
    ),
  ),
);

Future<bool> _mayUse(WorldTransfers transfers, String folder) async {
  try {
    realWorldFolder(folder, await transfers.places.rules);
    return true;
  } on SaveFolderException {
    return false;
  }
}

/// Has the person pick another folder for a world. Answers whether they did.
Future<bool> chooseFolder(
  BuildContext context, {
  required String worldId,
  required WorldTransfers transfers,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final folder = await transfers.places.pickFolder();
  if (folder == null) return false;
  if (!await _mayUse(transfers, folder)) {
    messenger.showSnackBar(const SnackBar(content: Text(_wrongFolder)));
    return false;
  }
  await transfers.useFolder(worldId, folder);
  return true;
}

/// Something to know, with a picture in front of it.
class _Fact extends StatelessWidget {
  const _Fact({
    required this.icon,
    required this.title,
    required this.text,
    this.color,
    this.button,
  });

  final IconData icon;
  final String title;
  final String text;
  final Color? color;
  final Widget? button;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 12,
    children: [
      Icon(icon, size: 20, color: color),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 2,
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
            ),
            Muted(text),
          ],
        ),
      ),
      ?button,
    ],
  );
}

/// The folder of a world, and the button that picks another.
class _FolderField extends StatefulWidget {
  const _FolderField({
    required this.transfers,
    required this.initial,
    required this.onChanged,
  });

  final WorldTransfers transfers;
  final String? initial;

  /// Gets null for a folder that can't be used.
  final void Function(String? folder) onChanged;

  @override
  State<_FolderField> createState() => _FolderFieldState();
}

class _FolderFieldState extends State<_FolderField> {
  late String? _folder = widget.initial;
  bool _isWrong = false;

  @override
  void initState() {
    super.initState();
    if (_folder case final folder?) unawaited(_use(folder));
  }

  Future<void> _pick() async {
    final folder = await widget.transfers.places.pickFolder();
    if (folder != null && mounted) await _use(folder);
  }

  Future<void> _use(String folder) async {
    final isFine = await _mayUse(widget.transfers, folder);
    if (!mounted) return;
    setState(() {
      _folder = folder;
      _isWrong = !isFine;
    });
    widget.onChanged(isFine ? folder : null);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final folder = _folder;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        const Text(
          'Folder of this world, on this computer',
          style: TextStyle(fontSize: 14),
        ),
        Row(
          spacing: 10,
          children: [
            Expanded(
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  border: Border.all(
                    color: _isWrong ? palette.danger : palette.muted,
                  ),
                  borderRadius: palette.corners,
                ),
                child: Row(
                  spacing: 10,
                  children: [
                    const Icon(Icons.folder_outlined, size: 20),
                    Expanded(
                      child: Text(
                        folder == null ? 'None yet' : shownFolder(folder),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            OutlinedButton(
              onPressed: () => unawaited(_pick()),
              child: const Text('Choose…'),
            ),
          ],
        ),
        if (_isWrong)
          const Problem(_wrongFolder)
        else
          const Muted(
            'Null9 remembers the folder on this computer, and looks at no '
            'other.',
          ),
      ],
    );
  }
}

/// Asks where a world goes, and says whose save it is.
class TakeWindow extends StatefulWidget {
  const TakeWindow({
    super.key,
    required this.session,
    required this.world,
    required this.transfers,
  });

  final Session session;
  final World world;
  final WorldTransfers transfers;

  @override
  State<TakeWindow> createState() => _TakeWindowState();
}

class _TakeWindowState extends State<TakeWindow> {
  String? _folder;

  /// How many files are in it now. Null while nobody knows.
  int? _files;

  Future<void> _use(String? folder) async {
    setState(() {
      _folder = folder;
      _files = null;
    });
    if (folder == null) return;
    final files = await countFiles(folder);
    if (mounted && folder == _folder) setState(() => _files = files);
  }

  void _take() {
    final folder = _folder;
    if (folder == null) return;
    Navigator.pop(context);
    unawaited(widget.transfers.take(widget.world, folder));
  }

  @override
  Widget build(BuildContext context) {
    final world = widget.world;
    final session = widget.session;
    final save = world.newest;
    final files = _files;
    final name = StreamerScope.safeText(context, world.name);
    return CallWindow(
      title: save == null ? 'Start $name' : 'Take $name',
      actions: [
        OutlinedButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed: _folder == null ? null : _take,
          icon: const Icon(Icons.download, size: 20),
          label: Text(save == null ? 'Start it' : 'Take it'),
        ),
      ],
      children: [
        if (save != null)
          _Fact(
            icon: worldIcon,
            title: 'The newest save',
            text:
                'From ${makerOf(session, save)}, '
                '${shelfTimeWithin(context, save.madeAt)}. '
                '${sizeText(save.size)} in ${filesText(save.files)}',
          )
        else
          const _Fact(
            icon: worldIcon,
            title: 'Nobody has given a save yet',
            text:
                'What is in the folder when you give the world back becomes '
                'the first one.',
          ),
        _FolderField(
          transfers: widget.transfers,
          initial: widget.transfers.folderOf(world.id),
          onChanged: _use,
        ),
        if (save != null && files != null && files > 0)
          _Fact(
            icon: Icons.history,
            title: files == 1
                ? '1 file is in this folder now'
                : '$files files are in this folder now',
            text:
                'Null9 puts ${files == 1 ? 'it' : 'them'} aside first, in a folder next to it.',
          ),
        if (save != null && save.madeBy != session.account.id)
          _Fact(
            icon: Icons.shield_outlined,
            title:
                'This save was made by '
                '${personOf(session, save.madeBy, save.madeByName)}',
            text:
                'Null9 checks that nothing lands outside the folder, and '
                'starts nothing from it. A bad save could still harm the game '
                'that opens it.',
          ),
      ],
    );
  }
}

/// Shows what goes to the server before it does.
class GiveWindow extends StatefulWidget {
  const GiveWindow({
    super.key,
    required this.session,
    required this.worldId,
    required this.name,
    required this.transfers,
    this.isCopy = false,
  });

  final Session session;
  final String worldId;
  final String name;
  final WorldTransfers transfers;

  /// Whether it goes beside the other saves, because the person no longer has the world.
  final bool isCopy;

  @override
  State<GiveWindow> createState() => _GiveWindowState();
}

class _GiveWindowState extends State<GiveWindow> {
  final _words = TextEditingController();
  WorldPage? _page;
  FolderLook? _look;
  bool _hasChanged = true;
  String? _pageProblem;
  String? _folderProblem;

  @override
  void initState() {
    super.initState();
    unawaited(_loadPage());
    unawaited(_lookNow());
  }

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  Future<void> _loadPage() async {
    setState(() => _pageProblem = null);
    try {
      final page = await widget.session.api.worlds.world(widget.worldId);
      if (mounted) setState(() => _page = page);
    } on ApiException catch (error) {
      if (mounted) setState(() => _pageProblem = error.message);
    }
  }

  Future<void> _lookNow() async {
    setState(() {
      _look = null;
      _folderProblem = null;
    });
    String? problem;
    FolderLook? look;
    var hasChanged = true;
    try {
      look = await widget.transfers.look(widget.worldId);
      hasChanged =
          widget.isCopy || widget.transfers.isChanged(widget.worldId, look);
      if (look.files.isEmpty) {
        problem = 'The folder is empty. Maybe the game saves somewhere else.';
      }
    } on SaveFolderException {
      problem = 'The folder is not there any more. $_wrongFolder';
    } on FolderBusy {
      problem = "The folder can't be read now. Close the game first.";
    } on SaveRefused catch (refusal) {
      problem =
          "Something in the folder can't go along. "
          '${sendRefusalText(refusal.problem, refusal.name)}';
    }
    if (!mounted) return;
    setState(() {
      _look = look;
      _hasChanged = hasChanged;
      _folderProblem = problem;
    });
  }

  Future<void> _otherFolder() async {
    final isOther = await chooseFolder(
      context,
      worldId: widget.worldId,
      transfers: widget.transfers,
    );
    if (isOther && mounted) await _lookNow();
  }

  void _send() {
    final GiveWindow(:transfers, :worldId, :isCopy) = widget;
    final words = _words.text.trim();
    Navigator.pop(context);
    unawaited(
      isCopy
          ? transfers.keepCopy(worldId, words: words)
          : transfers.giveBack(worldId, words: words),
    );
  }

  void _giveAsItWas() {
    Navigator.pop(context);
    unawaited(widget.transfers.giveBackAsItWas(widget.worldId));
  }

  Widget get _otherFolderButton => OutlinedButton(
    onPressed: () => unawaited(_otherFolder()),
    child: const Text('Other folder…'),
  );

  @override
  Widget build(BuildContext context) {
    final GiveWindow(:session, :transfers, :isCopy) = widget;
    final name = StreamerScope.safeText(context, widget.name);
    final page = _page;
    final look = _look;
    final folder = transfers.folderOf(widget.worldId);
    if (!_hasChanged && _folderProblem == null) {
      return CallWindow(
        title: 'Nothing has changed',
        actions: [
          _otherFolderButton,
          FilledButton(
            onPressed: _giveAsItWas,
            child: const Text('Give it back as it was'),
          ),
        ],
        children: const [
          Text(
            'The files are the same as when you took it. Maybe the game saves '
            'somewhere else.',
            style: TextStyle(fontSize: 16),
          ),
        ],
      );
    }
    final oldest = isCopy && page != null && page.copies.length >= mostSaves
        ? page.copies.last
        : null;
    return CallWindow(
      title: isCopy ? 'Keep yours as a copy?' : 'Give back $name',
      before: isCopy
          ? null
          : OutlinedButton(
              onPressed: _giveAsItWas,
              child: const Text("I didn't play"),
            ),
      close: 'Cancel',
      actions: [
        FilledButton.icon(
          onPressed: page == null || look == null || _folderProblem != null
              ? null
              : _send,
          icon: const Icon(Icons.upload, size: 20),
          label: Text(isCopy ? 'Keep mine' : 'Give it back'),
        ),
      ],
      children: [
        _Fact(
          icon: Icons.warning_amber_rounded,
          color: context.palette.danger,
          title: 'Close the game first',
          text:
              "Otherwise the save may not be complete. Null9 can't see "
              'whether it still runs.',
        ),
        if (_folderProblem case final problem?) ...[
          Problem(problem),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: _otherFolderButton,
          ),
        ] else
          _Fact(
            icon: Icons.folder_outlined,
            title: 'What goes to the server',
            text: look == null || folder == null
                ? 'Looking at the folder…'
                : 'Everything in ${shownFolder(folder)}: '
                      '${sizeText(look.size)} in '
                      '${filesText(look.files.length)}'
                      '${switch (look.changedAt) {
                        final at? => ', last changed ${agoText(context, at)}',
                        null => '',
                      }}',
            button: look == null
                ? null
                : OutlinedButton(
                    onPressed: () => unawaited(showFiles(context, look.files)),
                    child: const Text('Look'),
                  ),
          ),
        if (look != null && look.leftOut.isNotEmpty)
          Muted(
            'Shortcuts and links do not go along: '
            '${listed([for (final name in look.leftOut.take(3)) '"${shownSaveName(name)}"', if (look.leftOut.length > 3) '${look.leftOut.length - 3} more'])}.',
          ),
        LabelledField(
          label: 'What happened, if you like',
          controller: _words,
          longest: longestSaveWords,
        ),
        if (page != null)
          Muted(whoLoadsText(session, page))
        else if (_pageProblem case final problem?) ...[
          Problem(problem),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton(
              onPressed: () => unawaited(_loadPage()),
              child: const Text('Try again'),
            ),
          ),
        ] else
          const Muted('Counting who can take and download it…'),
        if (oldest != null)
          Text(
            '${_ownerOf(session, oldest)} copy from '
            '${shelfTimeWithin(context, oldest.madeAt)} is deleted for it, '
            'because only $mostSaves stay.',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
          ),
      ],
    );
  }
}

String _ownerOf(Session session, Save save) => save.madeBy == session.account.id
    ? 'Your'
    : "${personOf(session, save.madeBy, save.madeByName)}'s";

/// Lists files, the largest first.
Future<void> showFiles(BuildContext context, List<WorldFile> files) =>
    showCallWindow<void>(context, _FilesWindow(files: files));

class _FilesWindow extends StatelessWidget {
  const _FilesWindow({required this.files});

  static const _most = 20;

  final List<WorldFile> files;

  @override
  Widget build(BuildContext context) {
    final more = files.length - _most;
    return CallWindow(
      title: 'Files in the save',
      close: 'Close',
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final file in files.take(_most)) ...[
              Divider(height: 1, color: context.palette.line),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  spacing: 12,
                  children: [
                    Expanded(child: Text(shownSaveName(file.path))),
                    Muted(sizeText(file.size)),
                  ],
                ),
              ),
            ],
          ],
        ),
        if (more > 0)
          Muted(more == 1 ? 'And 1 smaller one' : 'And $more smaller ones'),
      ],
    );
  }
}

/// Adds a shared world to a game, with its first save if the person picks a folder.
class NewWorldWindow extends StatefulWidget {
  const NewWorldWindow({
    super.key,
    required this.session,
    required this.game,
    required this.transfers,
  });

  final Session session;
  final ShelfGame game;
  final WorldTransfers? transfers;

  @override
  State<NewWorldWindow> createState() => _NewWorldWindowState();
}

class _NewWorldWindowState extends State<NewWorldWindow> {
  final _name = TextEditingController();
  late final _audience = Audience(
    widget.session,
    widget.game.serverId,
    null,
    game: widget.game,
    verb: 'take and download',
  );
  String? _folder;
  String? _problem;
  bool _isBusy = false;

  @override
  void dispose() {
    _name.dispose();
    _audience.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      return setState(() => _problem = 'Type a name for the world first.');
    }
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    final NewWorldWindow(:session, :game, :transfers) = widget;
    try {
      final page = await session.api.worlds.add(
        game.id,
        name: name,
        roleIds: _audience.roleIds,
      );
      await session.shelves.load(game.serverId);
      if (!mounted) return;
      Navigator.pop(context);
      if (_folder case final folder? when transfers != null) {
        await transfers.take(page, folder);
        if (transfers.problemOf(page.id) == null) {
          await transfers.giveBack(page.id, words: '');
        }
      }
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _problem = problemText(session, error);
      });
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _audience,
    builder: (context, _) => CallWindow(
      title: 'Add a shared world',
      close: 'Cancel',
      actions: [
        FilledButton(
          onPressed: _isBusy || !_audience.isComplete
              ? null
              : () => unawaited(_add()),
          child: const Text('Add it'),
        ),
      ],
      children: [
        LabelledField(
          label: 'Name',
          controller: _name,
          autofocus: true,
          longest: longestWorldName,
          onChanged: (_) => setState(() => _problem = null),
        ),
        Semantics(
          header: true,
          child: const Text(
            'Who can see and take it',
            style: TextStyle(fontSize: 15),
          ),
        ),
        AudiencePicker(session: widget.session, audience: _audience),
        if (widget.transfers case final transfers?) ...[
          _FolderField(
            transfers: transfers,
            initial: null,
            onChanged: (folder) => setState(() => _folder = folder),
          ),
          Muted(
            _folder == null
                ? 'With a folder, what is in it becomes the first save. Without '
                      'one, whoever starts the world gives it.'
                : 'Everything in this folder goes to the server now, as the '
                      'first save. Close the game first.',
          ),
        ] else
          const Muted('Whoever starts the world gives the first save.'),
        if (_problem case final problem?) Problem(problem),
      ],
    ),
  );
}

/// Chooses who can see and take a world.
class WorldAudienceWindow extends StatefulWidget {
  const WorldAudienceWindow({
    super.key,
    required this.session,
    required this.game,
    required this.world,
  });

  final Session session;
  final ShelfGame game;
  final World world;

  @override
  State<WorldAudienceWindow> createState() => _WorldAudienceWindowState();
}

class _WorldAudienceWindowState extends State<WorldAudienceWindow> {
  late final _audience = Audience(
    widget.session,
    widget.game.serverId,
    widget.world.roleIds,
    game: widget.game,
    verb: 'take and download',
  );
  bool _isBusy = false;
  String? _problem;

  @override
  void dispose() {
    _audience.dispose();
    super.dispose();
  }

  bool get _isSame {
    final now = _audience.roleIds;
    final before = widget.world.roleIds;
    return (now == null) == (before == null) &&
        listEquals([...?now]..sort(), [...?before]..sort());
  }

  Future<void> _save() async {
    final WorldAudienceWindow(:session, :world) = widget;
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      if (!await _audience.count()) {
        _problem = _audience.problem == null
            ? 'The people who can take it just changed. Look at the number '
                  'again, then save.'
            : _audience.problem!.message;
        return;
      }
      if (!mounted ||
          !await askToClose(
            context,
            session,
            title: world.name,
            audience: _audience,
            before: world.roleIds,
            warning: 'Whoever took or saved it still has their files.',
          )) {
        return;
      }
      session.shelves.worldChanged(
        await session.api.worlds.change(
          world.id,
          revision: world.revision,
          roleIds: (_audience.roleIds,),
        ),
      );
      if (mounted) Navigator.pop(context);
    } on ApiException catch (error) {
      _problem = error.problem == ApiProblem.conflict
          ? 'Someone else changed this just now. Close this and look at it '
                'again first.'
          : problemText(session, error);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _audience,
    builder: (context, _) => CallWindow(
      title: 'Who can take ${widget.world.name}',
      close: 'Cancel',
      actions: [
        FilledButton(
          onPressed:
              _isBusy ||
                  _isSame ||
                  !_audience.isComplete ||
                  _audience.readers == null && _audience.problem == null
              ? null
              : () => unawaited(_save()),
          child: const Text('Save'),
        ),
      ],
      children: [
        AudiencePicker(session: widget.session, audience: _audience),
        if (_problem case final problem?) Problem(problem),
      ],
    ),
  );
}

/// The last saves of a world, and the copies beside them.
class SavesWindow extends StatefulWidget {
  const SavesWindow({
    super.key,
    required this.session,
    required this.world,
    required this.transfers,
  });

  final Session session;
  final World world;
  final WorldTransfers? transfers;

  @override
  State<SavesWindow> createState() => _SavesWindowState();
}

class _SavesWindowState extends State<SavesWindow> {
  /// What is going on with a save, in words.
  String? _busy;
  String? _problem;

  /// Does something with a whole save, which takes a while.
  Future<void> _do(String what, Future<void> Function() work) async {
    setState(() {
      _busy = what;
      _problem = null;
    });
    String? problem;
    try {
      await work();
    } on ApiException catch (error) {
      problem = error.message;
    } on SaveRefused catch (refusal) {
      problem =
          'Null9 did not unpack this save. '
          '${refusalText(refusal.problem, refusal.name)}';
    } on SaveFolderException {
      problem = "That folder can't be used. Pick another one.";
    } on FileSystemException {
      problem = 'The files could not be written. The drive may be full.';
    }
    if (!mounted) return;
    setState(() {
      _busy = null;
      _problem = problem;
    });
  }

  Future<void> _look(WorldTransfers transfers, Save save) =>
      _do('Getting the save to look at it…', () async {
        final files = await transfers.filesOf(save);
        if (mounted) await showFiles(context, files);
      });

  Future<void> _saveElsewhere(WorldTransfers transfers, Save save) async {
    final parent = await transfers.places.pickFolder();
    if (parent == null || !mounted) return;
    await _do('Saving it…', () async {
      final folder = await transfers.saveElsewhere(
        save,
        name: widget.world.name,
        parent: parent,
      );
      await transfers.places.openFolder(folder);
    });
  }

  Future<void> _makeNewest(WorldPage page, Save save) {
    final place = page.saves.indexWhere((one) => one.id == save.id);
    final after = [save, ...page.saves.where((one) => one.id != save.id)];
    final stay = savesThatStay(after);
    final goes = after.where((one) => !stay.contains(one)).firstOrNull;
    final stays = switch (place) {
      < 0 => 'The other saves stay in the list.',
      1 => 'The newer one stays in the list.',
      _ => 'The $place newer ones stay in the list.',
    };
    return showDialog<bool>(
      context: context,
      builder: (context) => ActionDialog(
        session: widget.session,
        title: 'Go back to ${shelfTimeWithin(context, save.madeAt)}?',
        action: 'Make it the newest',
        onAction: () async => widget.session.shelves.worldChanged(
          await widget.session.api.worlds.makeNewest(save.id),
        ),
        children: [
          Text(
            'Whoever takes the world next gets this save. '
            '${goes == null ? stays : '${_ownerOf(widget.session, goes)} save from ${shelfTimeWithin(context, goes.madeAt)} is deleted for it, because only $mostSaves stay.'}',
            style: const TextStyle(fontSize: 16),
          ),
        ],
      ),
    );
  }

  Widget _row(WorldPage page, Save save, {required bool isCopy}) {
    final session = widget.session;
    final transfers = widget.transfers;
    final isNewest = save.id == page.newest?.id;
    final time = shelfTime(context, save.madeAt);
    final words = saveWords(save);
    final base = isCopy
        ? page.saves.where((one) => one.id == save.buildsOn).firstOrNull
        : null;
    final who = save.madeBy == session.account.id
        ? 'You'
        : personOf(session, save.madeBy, save.madeByName);
    final holder = switch (page.taken) {
      final taken? when taken.by == session.account.id => 'you have it',
      final taken? => '${personOf(session, taken.by, taken.byName)} has it',
      null => null,
    };
    return Row(
      children: [
        Expanded(
          child: MergeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Text(
                  isNewest
                      ? 'Newest: ${shelfTimeWithin(context, save.madeAt)}'
                      : time,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Muted(
                  [
                    '$who, ${sizeText(save.size)}',
                    if (words != null) StreamerScope.safeText(context, words),
                    if (base != null)
                      'It goes back to ${shelfTimeWithin(context, base.madeAt)}',
                  ].join('. '),
                ),
              ],
            ),
          ),
        ),
        if (transfers != null)
          MenuAnchor(
            menuChildren: [
              MenuRow(
                icon: Icons.expand_less,
                text: holder == null || isNewest
                    ? 'Make it the newest…'
                    : 'Make it the newest: $holder',
                onPressed: isNewest || holder != null
                    ? null
                    : () => unawaited(_makeNewest(page, save)),
              ),
              MenuRow(
                icon: Icons.download,
                text: 'Save it somewhere else…',
                onPressed: _busy != null
                    ? null
                    : () => unawaited(_saveElsewhere(transfers, save)),
              ),
              MenuRow(
                icon: Icons.description_outlined,
                text: 'Look at the files',
                onPressed: _busy != null
                    ? null
                    : () => unawaited(_look(transfers, save)),
              ),
            ],
            builder: (context, menu, _) => IconButton(
              tooltip: 'More for the save from $time',
              onPressed: () => menu.isOpen ? menu.close() : menu.open(),
              icon: const Icon(Icons.more_horiz),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final world = widget.world;
    return CallWindow(
      title: 'Saves of ${StreamerScope.safeText(context, world.name)}',
      close: 'Close',
      children: [
        if (_busy case final busy?) Muted(busy),
        if (_problem case final problem?) Problem(problem),
        ListenableBuilder(
          listenable: session.shelves,
          builder: (context, _) => Loaded<WorldPage>(
            load: () => session.api.worlds.world(world.id),
            version: session.shelves.game(world.gameId),
            builder: (context, page, _) {
              final line = Divider(height: 17, color: context.palette.line);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (page.saves.isEmpty)
                    const Text('Nobody has given a save yet.'),
                  for (final save in page.saves) ...[
                    line,
                    _row(page, save, isCopy: false),
                  ],
                  if (page.copies.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    Semantics(
                      header: true,
                      child: const Text(
                        'Copies',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    const Muted(
                      'Saves from people who did not have the world at that '
                      'time',
                    ),
                    for (final save in page.copies) ...[
                      line,
                      _row(page, save, isCopy: true),
                    ],
                  ],
                  const SizedBox(height: 16),
                  const Muted(
                    'The last $mostSaves saves stay. If all of them are from '
                    'one person, the newest from someone else stays too.',
                  ),
                ],
              );
            },
          ),
        ),
        if (widget.transfers == null) const WorksOnComputers(),
      ],
    );
  }
}
