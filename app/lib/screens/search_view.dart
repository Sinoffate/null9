import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../ai/models.dart';
import '../api/models.dart';
import '../api/null9_api.dart';
import '../direct/direct_messages.dart';
import '../direct/direct_parts.dart';
import '../direct/direct_words.dart';
import '../game_shelf/shelf.dart' show FoundSection;
import '../game_shelf/shelf_words.dart' show gamesIcon;
import '../message_body/message_body.dart';
import '../permissions/parts.dart' show Muted;
import '../permissions/ranks.dart';
import '../quick_switcher/quick_switcher.dart' show KeySign;
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'message_tile.dart';
import 'parts.dart';

/// Finds messages and replies on the server on screen.
class SearchView extends StatefulWidget {
  const SearchView({
    super.key,
    required this.session,
    required this.onOpen,
    required this.onOpenChat,
    required this.onOpenSection,
    this.words = '',
    this.onJump,
    this.jumpKey,
  });

  final Session session;
  final Future<void> Function(Message message) onOpen;

  /// Opens a private conversation at a message.
  final void Function(DirectChat chat, DirectMessage message) onOpenChat;

  /// Opens a section on the game shelf.
  final void Function(FoundSection section) onOpenSection;

  /// What it looks for at once. Empty to wait for someone to type.
  final String words;

  /// Opens the quick switcher. Null without one.
  final VoidCallback? onJump;

  /// The key that does the same. Null if it has none.
  final String? jumpKey;

  @override
  State<SearchView> createState() => _SearchViewState();
}

class _SearchViewState extends State<SearchView> {
  late final _field = TextEditingController(text: widget.words);

  /// What the results are for.
  String _query = '';
  List<Message>? _found;
  bool _hasMore = false;
  Set<String> _foundInPictures = const {};

  /// The sections on the game shelf that have these words.
  List<FoundSection> _foundOnShelf = const [];
  bool _isShelfMissing = false;

  /// Whether to look in private conversations, which only this device can.
  bool _isHere = false;
  List<DirectFound>? _foundHere;
  bool _isBusy = false;
  String? _problem;

  /// Counts the searches, so that a slow answer can't replace a newer one.
  int _search = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final query = _field.text.trim();
    if (query.isEmpty) return;
    _query = query;
    _found = null;
    _foundHere = null;
    _foundInPictures = const {};
    _foundOnShelf = const [];
    _isShelfMissing = false;
    await (_isHere ? _look() : Future.wait([_load(), _loadShelf()]));
  }

  Future<void> _load() async {
    final search = ++_search;
    final session = widget.session;
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      final page = await session.api.search(
        session.serverId!,
        _query,
        before: _found?.lastOrNull?.seq,
      );
      if (!mounted || search != _search) return;
      _found = [...?_found, ...page.messages];
      _hasMore = page.hasMore;
      _foundInPictures = {..._foundInPictures, ...page.foundInPictures};
    } on ApiException catch (error) {
      if (!mounted || search != _search) return;
      _problem = error.message;
    }
    setState(() => _isBusy = false);
  }

  Future<void> _loadShelf() async {
    final session = widget.session;
    final serverId = session.serverId!;
    if (!session.shelves.isThereOn(serverId)) return;
    final query = _query;
    bool isOld() => !mounted || query != _query || _isHere;
    try {
      final found = await session.api.shelf.search(serverId, query);
      if (!isOld()) setState(() => _foundOnShelf = found);
    } on ApiException {
      if (!isOld()) setState(() => _isShelfMissing = true);
    }
  }

  /// Looks in what is stored on this device.
  Future<void> _look() async {
    final search = ++_search;
    final direct = widget.session.readyDirect;
    if (direct == null) return;
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      final found = await direct.search(_query);
      if (!mounted || search != _search) return;
      _foundHere = found;
    } on ApiException catch (error) {
      if (!mounted || search != _search) return;
      _problem = error.message;
    }
    setState(() => _isBusy = false);
  }

  void _setHere(bool isHere) {
    if (isHere == _isHere) return;
    _search++;
    setState(() {
      _isHere = isHere;
      _isBusy = false;
      _problem = null;
      _found = null;
      _foundHere = null;
      _foundOnShelf = const [];
      _isShelfMissing = false;
      _hasMore = false;
    });
  }

  Widget _resultHere(DirectFound found) {
    final session = widget.session;
    final (:chat, :message) = found;
    return OpenableMessage(
      onTap: () => widget.onOpenChat(chat, message),
      child: MessageFrame(
        authorId: message.authorId,
        name: message.authorId == session.account.id
            ? 'You'
            : session.nameInChat(chat, message.authorId),
        time: message.at,
        detail:
            'in ${nameOfChat(chat)}, '
            '${MaterialLocalizations.of(context).formatMediumDate(message.at)}',
        children: [
          ReadableWidth(
            child: MessageBody(
              text: message.body,
              mentionName: (id) => session.nameInChat(chat, id),
              hasMoments: session.triesLater,
              hasSpoilers: session.triesLater,
            ),
          ),
        ],
      ),
    );
  }

  Widget _result(Message message) {
    final session = widget.session;
    final channel = session.server?.channels
        .where((channel) => channel.id == message.channelId)
        .firstOrNull;
    final place = [
      '${message.threadRootId == null ? '' : 'thread '}'
          'in ${channel?.name ?? 'a channel that is gone'}',
      MaterialLocalizations.of(context).formatMediumDate(message.createdAt),
    ].join(', ');
    return OpenableMessage(
      onTap: () => widget.onOpen(message),
      child: MessageFrame(
        authorId: message.authorId,
        name: message.authorId == session.account.id
            ? 'You'
            : message.authorName,
        nameColour: context.palette.roleOnMain(
          session.colourRoleOf(message.authorId)?.color,
        ),
        isServer: message.kind == MessageKind.celebration && session.triesLater,
        news: session.showsGameNews ? message.news : null,
        time: message.createdAt,
        detail: place,
        children: [
          MessageContent(
            session: session,
            message: message,
            foundInPictures: _foundInPictures,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final found = _isHere ? _foundHere : _found;
    final hasDirect = widget.session.readyDirect != null;
    return ListView(
      padding: context.palette.page(),
      children: [
        // Only until someone searches, because then they look for messages.
        if (widget.onJump case final onJump? when _query.isEmpty) ...[
          _JumpLine(onTap: onJump, hotkey: widget.jumpKey),
          const SizedBox(height: 16),
        ],
        if (hasDirect) ...[
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: SegmentedButton(
              segments: [
                ButtonSegment(
                  value: false,
                  label: Text(widget.session.server?.name ?? 'This server'),
                ),
                const ButtonSegment(value: true, label: Text('On this device')),
              ],
              selected: {_isHere},
              onSelectionChanged: (chosen) => _setHere(chosen.single),
            ),
          ),
          const SizedBox(height: 16),
        ],
        LabelledField(
          label: 'Words to find',
          controller: _field,
          autofocus: true,
          onSubmitted: _start,
        ),
        const SizedBox(height: 8),
        Text(
          _isHere
              ? 'Finds whole words in your direct messages. The words are not sent '
                    'to the server, and only what is on this device can be found.'
              : 'Finds whole words. Use "quotes" for an exact phrase, and -word to '
                    'leave a word out.',
          style: TextStyle(fontSize: 14, color: context.palette.muted),
        ),
        const SizedBox(height: 12),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: FilledButton(onPressed: _start, child: const Text('Search')),
        ),
        const SizedBox(height: 16),
        if (_foundOnShelf.isNotEmpty) ...[
          const PageHeading('On the game shelf', size: 16),
          const SizedBox(height: 8),
          for (final section in _foundOnShelf)
            _ShelfLine(
              section: section,
              onTap: () => widget.onOpenSection(section),
            ),
          const SizedBox(height: 16),
        ] else if (_isShelfMissing)
          const Padding(
            padding: EdgeInsets.only(bottom: 16),
            child: Muted('The game shelf could not be searched.'),
          ),
        if (found != null)
          Semantics(
            liveRegion: true,
            child: Text(
              found.isEmpty
                  ? 'Nothing found for $_query.'
                  : _hasMore
                  ? 'The newest ${found.length} messages for $_query'
                  : found.length == 1
                  ? '1 message for $_query'
                  : '${found.length} messages for $_query',
              style: TextStyle(fontSize: 15, color: context.palette.muted),
            ),
          ),
        if (!_isHere &&
            found != null &&
            found.isEmpty &&
            widget.session.triesLater)
          Text(
            'Pictures are found only by words that a device could read.',
            style: TextStyle(fontSize: 14, color: context.palette.muted),
          ),
        if (_isHere)
          for (final one in _foundHere ?? const <DirectFound>[])
            _resultHere(one)
        else
          for (final message in _found ?? const <Message>[]) _result(message),
        if (_problem case final problem?)
          Note(
            text: problem,
            action: OutlinedButton(
              onPressed: _isHere ? _look : _load,
              child: const Text('Try again'),
            ),
          )
        else if (_isBusy)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: Text('Searching…')),
          )
        else if (_hasMore)
          OutlinedButton(onPressed: _load, child: const Text('Show older')),
      ],
    );
  }
}

class _ShelfLine extends StatelessWidget {
  const _ShelfLine({required this.section, required this.onTap});

  final FoundSection section;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 12),
    shape: RoundedRectangleBorder(borderRadius: context.palette.corners),
    leading: const Icon(gamesIcon),
    title: Text(StreamerScope.safeText(context, section.title)),
    subtitle: Text(StreamerScope.safeText(context, section.gameName)),
    onTap: onTap,
  );
}

class _JumpLine extends StatelessWidget {
  const _JumpLine({required this.onTap, required this.hotkey});

  final VoidCallback onTap;
  final String? hotkey;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Material(
      color: palette.panel,
      borderRadius: palette.corners,
      child: InkWell(
        borderRadius: palette.corners,
        onTap: onTap,
        child: MergeSemantics(
          child: Semantics(
            button: true,
            child: Container(
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                spacing: 12,
                children: [
                  const Icon(Icons.search, size: 20),
                  const Expanded(
                    child: Text(
                      'Jump to a channel or person',
                      style: TextStyle(fontSize: 16),
                    ),
                  ),
                  if (hotkey case final name?) KeySign(name: name),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
