import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../permissions/ranks.dart';
import '../quick_switcher/quick_switcher.dart' show KeySign;
import '../state/session.dart';
import '../theme/palette.dart';
import 'message_tile.dart';
import 'parts.dart';

/// Finds messages and replies on the server on screen.
class SearchView extends StatefulWidget {
  const SearchView({
    super.key,
    required this.session,
    required this.onOpen,
    this.words = '',
    this.onJump,
    this.jumpKey,
  });

  final Session session;
  final Future<void> Function(Message message) onOpen;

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
    await _load();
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
    } on ApiException catch (error) {
      if (!mounted || search != _search) return;
      _problem = error.message;
    }
    setState(() => _isBusy = false);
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
        time: message.createdAt,
        detail: place,
        children: [MessageContent(session: session, message: message)],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final found = _found;
    return ListView(
      padding: context.palette.page(),
      children: [
        // Only until someone searches, because then they look for messages.
        if (widget.onJump case final onJump? when _query.isEmpty) ...[
          _JumpLine(onTap: onJump, hotkey: widget.jumpKey),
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
          'Finds whole words. Use "quotes" for an exact phrase, and -word to '
          'leave a word out.',
          style: TextStyle(fontSize: 14, color: context.palette.muted),
        ),
        const SizedBox(height: 12),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: FilledButton(onPressed: _start, child: const Text('Search')),
        ),
        const SizedBox(height: 16),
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
        for (final message in found ?? const <Message>[]) _result(message),
        if (_problem case final problem?)
          Note(
            text: problem,
            action: OutlinedButton(
              onPressed: _load,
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
