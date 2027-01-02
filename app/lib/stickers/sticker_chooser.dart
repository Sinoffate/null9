import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../files/file_settings.dart';
import '../files/outgoing_file.dart';
import '../files/picture_motion.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../theme/palette.dart';
import 'sticker_picture.dart';
import 'sticker_to_send.dart';
import 'sticker_view.dart';

/// The stickers that someone sent last from this device, for each server.
class UsedStickers {
  const UsedStickers(this._settings, this._serverId);

  final Settings? _settings;
  final String _serverId;

  static const _most = 8;

  String get _key => 'stickers.used.$_serverId';

  /// The newest first.
  List<String> get ids => [...?_settings?.choice<String>(_key)?.split(' ')];

  void add(String id) => _settings?.setChoice(
    _key,
    [id, ...ids.where((other) => other != id)].take(_most).join(' '),
  );
}

/// The stickers to choose from, with a search. A press sends one.
class StickerChooser extends StatefulWidget {
  const StickerChooser(
    this.session,
    this.serverId, {
    super.key,
    required this.isPrivate,
    this.addsToMessage = false,
    required this.onChosen,
    required this.onMake,
  });

  final Session session;

  /// The one to begin with.
  final String serverId;

  /// Whether it goes into a private message. Those can have one of any server, and nothing
  /// remembers which, because the pictures of the ones used last load first.
  final bool isPrivate;

  /// Whether the sticker goes along with what the person is writing.
  final bool addsToMessage;
  final ValueChanged<OutgoingFile> onChosen;

  /// Makes a new one for this server.
  final ValueChanged<String> onMake;

  @override
  State<StickerChooser> createState() => _StickerChooserState();
}

class _StickerChooserState extends State<StickerChooser> {
  late String _serverId = widget.serverId;
  final _search = TextEditingController();
  final _searchFocus = FocusNode();

  /// By their place in what is shown, those used last in front.
  final List<FocusNode> _tiles = [];
  int _columns = 1;

  /// What is pointed at or has the focus.
  ServerSticker? _shown;

  /// Whether the person asked for the pictures, if they don't load by themselves.
  bool _isAsked = false;

  Session get _session => widget.session;
  StickerList? get _list => _session.stickersOf(_serverId);

  /// Sealed messages are only for people who can't be asked first.
  bool get _mayMake => !widget.isPrivate && _session.mayMakeStickers(_serverId);

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    for (final node in _tiles) {
      node.dispose();
    }
    super.dispose();
  }

  void _send(ServerSticker sticker) {
    if (widget.isPrivate) {
      return widget.onChosen(
        stickerToSeal(_session, _serverId, _list!, sticker),
      );
    }
    UsedStickers(FileSettings.of(context), _serverId).add(sticker.id);
    widget.onChosen(stickerToShare(_session, sticker));
  }

  /// Moves between the stickers. Typing goes on in the search.
  KeyEventResult _onKey(int at, List<int> sections, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final to = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => at - 1,
      LogicalKeyboardKey.arrowRight => at + 1,
      LogicalKeyboardKey.arrowUp => _inNextRow(at, sections, isUp: true),
      LogicalKeyboardKey.arrowDown => _inNextRow(at, sections, isUp: false),
      LogicalKeyboardKey.home => 0,
      LogicalKeyboardKey.end => _count(sections) - 1,
      _ => null,
    };
    if (to != null) {
      if (to < 0) {
        _searchFocus.requestFocus();
      } else if (to < _count(sections)) {
        _tiles[to].requestFocus();
      }
      return KeyEventResult.handled;
    }
    final keys = HardwareKeyboard.instance;
    final letter = event.character;
    if (letter == null ||
        letter.trim().isEmpty ||
        letter.codeUnitAt(0) < 0x20 ||
        letter.codeUnitAt(0) == 0x7F ||
        keys.isControlPressed ||
        keys.isAltPressed ||
        keys.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final text = _search.text + letter;
    _search.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _searchFocus.requestFocus();
    setState(() {});
    return KeyEventResult.handled;
  }

  static int _count(List<int> sections) =>
      sections.fold(0, (sum, one) => sum + one);

  /// The place above or below, also in another section. Below 0 is above the first row.
  int _inNextRow(int at, List<int> sections, {required bool isUp}) {
    final rows = <(int start, int length)>[];
    var start = 0;
    for (final length in sections) {
      for (var i = 0; i < length; i += _columns) {
        rows.add((start + i, min(_columns, length - i)));
      }
      start += length;
    }
    final row = rows.indexWhere((row) => at >= row.$1 && at < row.$1 + row.$2);
    final column = at - rows[row].$1;
    final next = rows.elementAtOrNull(isUp ? row - 1 : row + 1);
    if (isUp && row == 0) return -1;
    return next == null ? at : next.$1 + min(column, next.$2 - 1);
  }

  Widget _heading(String text) => SliverToBoxAdapter(
    child: Semantics(
      header: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 14, color: context.palette.muted),
        ),
      ),
    ),
  );

  Widget _tile(ServerSticker sticker, int at, List<int> sections) {
    final palette = context.palette;
    final isTouch = defaultTargetPlatform == TargetPlatform.android;
    final isMarked = _tiles[at].hasFocus;
    return Focus(
      skipTraversal: true,
      canRequestFocus: false,
      onKeyEvent: (_, event) => _onKey(at, sections, event),
      child: Semantics(
        button: true,
        label: '${sticker.name}, sticker',
        excludeSemantics: true,
        onTap: () => _send(sticker),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            focusNode: _tiles[at],
            borderRadius: palette.corners,
            onTap: () => _send(sticker),
            onLongPress: isTouch ? () => _showLarge(sticker) : null,
            onHover: (isIn) => _mark(sticker, isIn: isIn),
            onFocusChange: (isIn) => _mark(sticker, isIn: isIn),
            child: Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                border: Border.all(
                  width: 2,
                  color: isMarked ? palette.accent : Colors.transparent,
                ),
                borderRadius: palette.corners,
              ),
              child: LayoutBuilder(
                builder: (_, box) => StickerImage(
                  _session,
                  sticker,
                  side: box.biggest.shortestSide,
                  loads: true,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _mark(ServerSticker sticker, {required bool isIn}) {
    if (isIn) {
      setState(() => _shown = sticker);
    } else if (_shown == sticker) {
      setState(() => _shown = null);
    }
  }

  void _showLarge(ServerSticker sticker) => unawaited(
    showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        child: GestureDetector(
          onTap: () => Navigator.pop(context),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 16,
              children: [
                PictureMotionControl(
                  builder: (_, _) =>
                      StickerImage(_session, sticker, side: 220, loads: true),
                ),
                Text(
                  sticker.name,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Widget _none() => Center(
    child: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 12,
        children: [
          const Icon(stickerIcon, size: 28),
          const Text(
            'No stickers yet',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          Text(
            _mayMake
                ? 'Make one from a picture in a channel, or from a file.'
                : 'People who may add emoji and GIFs can make them.',
            textAlign: TextAlign.center,
            style: TextStyle(color: context.palette.muted),
          ),
          if (_mayMake)
            FilledButton.icon(
              onPressed: () => widget.onMake(_serverId),
              icon: const Icon(Icons.add),
              label: const Text('Make a sticker'),
            ),
        ],
      ),
    ),
  );

  Widget _names(List<ServerSticker> found) => SingleChildScrollView(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final sticker in found)
              OutlinedButton(
                onPressed: () => _send(sticker),
                child: Text(sticker.name),
              ),
          ],
        ),
        TextButton(
          onPressed: () => setState(() => _isAsked = true),
          child: const Text(
            'Load these pictures',
            style: TextStyle(decoration: TextDecoration.underline),
          ),
        ),
      ],
    ),
  );

  Widget _grid(List<ServerSticker> used, List<ServerSticker> found) {
    final sections = [if (used.isNotEmpty) used.length, found.length];
    while (_tiles.length < _count(sections)) {
      _tiles.add(FocusNode());
    }
    final name =
        _session.servers
            .where((server) => server.id == _serverId)
            .firstOrNull
            ?.name ??
        'This server';
    Widget part(List<ServerSticker> all, int from) => SliverGrid.builder(
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: _columns,
        mainAxisSpacing: 4,
        crossAxisSpacing: 4,
      ),
      itemCount: all.length,
      itemBuilder: (_, i) => _tile(all[i], from + i, sections),
    );
    return LayoutBuilder(
      builder: (context, box) {
        _columns = max(
          2,
          // Fingers need more room.
          box.maxWidth ~/
              (defaultTargetPlatform == TargetPlatform.android ? 110 : 84),
        );
        return PictureMotionControl(
          builder: (_, _) => CustomScrollView(
            slivers: [
              if (used.isNotEmpty) ...[_heading('Used last'), part(used, 0)],
              _heading(name),
              part(found, used.length),
            ],
          ),
        );
      },
    );
  }

  Widget _content(StickerList? list) {
    if (list == null) return const Center(child: Text('Loading…'));
    if (list.all.isEmpty) return _none();
    final wanted = _search.text.trim();
    final found = [
      for (final one in list.all)
        if (one.name.toLowerCase().contains(wanted.toLowerCase())) one,
    ];
    if (found.isEmpty) {
      return Align(
        alignment: AlignmentDirectional.topStart,
        child: Semantics(
          liveRegion: true,
          child: Text(
            'No sticker has "$wanted" in its name.',
            style: TextStyle(color: context.palette.muted),
          ),
        ),
      );
    }
    if (!FileSettings.loadsPictures(context) && !_isAsked) {
      return _names(found);
    }
    return _grid([
      if (wanted.isEmpty && !widget.isPrivate)
        for (final id in UsedStickers(FileSettings.of(context), _serverId).ids)
          ?list.byId[id],
    ], found);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session,
    builder: (context, _) {
      final list = _list;
      final muted = TextStyle(fontSize: 14, color: context.palette.muted);
      final servers = _session.servers;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          if (widget.isPrivate && servers.length > 1)
            DropdownButtonFormField<String>(
              initialValue: _serverId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Stickers of'),
              items: [
                for (final server in servers)
                  DropdownMenuItem(
                    value: server.id,
                    child: Text(server.name, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (id) => setState(() => _serverId = id!),
            ),
          Row(
            spacing: 8,
            children: [
              Expanded(
                child: CallbackShortcuts(
                  bindings: {
                    const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                        _tiles.firstOrNull?.requestFocus(),
                  },
                  child: TextField(
                    controller: _search,
                    focusNode: _searchFocus,
                    // On a phone, the keyboard would cover the stickers.
                    autofocus: defaultTargetPlatform != TargetPlatform.android,
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Find a sticker',
                    ),
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (_) {
                      final wanted = _search.text.trim().toLowerCase();
                      final first = list?.all
                          .where(
                            (one) => one.name.toLowerCase().contains(wanted),
                          )
                          .firstOrNull;
                      // Enter in an empty search would send one by accident.
                      if (wanted.isNotEmpty && first != null) _send(first);
                    },
                  ),
                ),
              ),
              if (_mayMake)
                IconButton.outlined(
                  tooltip: 'Make a sticker',
                  onPressed: () => widget.onMake(_serverId),
                  icon: const Icon(Icons.add),
                ),
            ],
          ),
          Expanded(child: _content(list)),
          if (list != null && list.all.isNotEmpty)
            Row(
              spacing: 12,
              children: [
                Expanded(
                  child: Text(
                    _shown?.name ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                ConstrainedBox(
                  // Next to it, the name has room in every size of text.
                  constraints: const BoxConstraints(maxWidth: 210),
                  child: Text(
                    widget.addsToMessage
                        ? 'A press adds it to your message'
                        : 'A press sends it',
                    textAlign: TextAlign.end,
                    style: muted,
                  ),
                ),
              ],
            ),
        ],
      );
    },
  );
}
