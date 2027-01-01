import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../emoji/emoji_picture.dart';
import '../screens/parts.dart';
import '../theme/palette.dart';
import 'emoji.dart';
import 'reaction_row.dart';

/// An emoji that everyone has, or one of a server by its name between colons and its id.
typedef ChosenEmoji = ({String emoji, String? customId});

/// Has the person choose an emoji, also from [own], those of a server. Answers null if they
/// closed it.
Future<ChosenEmoji?> chooseEmoji(
  BuildContext context, {
  String title = 'Add a reaction',
  EmojiList? own,
  String? serverName,
  VoidCallback? onGifs,
}) => showDialog<ChosenEmoji>(
  context: context,
  builder: (_) =>
      _Chooser(title: title, own: own, serverName: serverName, onGifs: onGifs),
);

class _Chooser extends StatefulWidget {
  const _Chooser({required this.title, this.own, this.serverName, this.onGifs});

  final String title;
  final EmojiList? own;
  final String? serverName;

  /// Goes on to the GIFs instead.
  final VoidCallback? onGifs;

  @override
  State<_Chooser> createState() => _ChooserState();
}

class _ChooserState extends State<_Chooser> {
  List<String> _found = findEmoji('');

  late List<ServerEmoji> _own = widget.own?.all ?? const [];

  void _choose(String emoji) =>
      Navigator.pop<ChosenEmoji>(context, (emoji: emoji, customId: null));

  void _chooseOwn(ServerEmoji emoji) => Navigator.pop<ChosenEmoji>(context, (
    emoji: ':${emoji.name}:',
    customId: emoji.id,
  ));

  void _search(String text) => setState(() {
    _found = findEmoji(text);
    if (widget.own case final own?) {
      final name = text.trim().replaceAll(':', '').replaceAll(' ', '_');
      _own = ownEmojiCalled(name, own);
    }
  });

  Widget _heading(String text) => SliverToBoxAdapter(
    child: Semantics(
      header: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Text(
          text,
          style: TextStyle(fontSize: 14, color: context.palette.muted),
        ),
      ),
    ),
  );

  Widget _grid(List<Widget> children) =>
      SliverGrid.extent(maxCrossAxisExtent: 52, children: children);

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SizedBox(
      width: 420,
      height: 360,
      child: Column(
        spacing: 12,
        children: [
          TextField(
            // On a phone, the keyboard would cover the emoji.
            autofocus: defaultTargetPlatform != TargetPlatform.android,
            decoration: const InputDecoration(
              hintText: 'Search, or type any emoji',
            ),
            onChanged: _search,
            onSubmitted: (_) {
              if (_own.firstOrNull case final first?) {
                _chooseOwn(first);
              } else if (_found.firstOrNull case final first?) {
                _choose(first);
              }
            },
          ),
          Expanded(
            child: _found.isEmpty && _own.isEmpty
                ? const Center(child: Text('Nothing found.'))
                : CustomScrollView(
                    slivers: [
                      if (_own.isNotEmpty) ...[
                        _heading(widget.serverName ?? 'This server'),
                        _grid([
                          for (final emoji in _own)
                            IconButton(
                              key: ValueKey(emoji.id),
                              padding: EdgeInsets.zero,
                              tooltip: emoji.name,
                              onPressed: () => _chooseOwn(emoji),
                              icon: ExcludeSemantics(
                                child: IgnorePointer(
                                  child: EmojiPicture(emoji, size: 28),
                                ),
                              ),
                            ),
                        ]),
                        if (_found.isNotEmpty) _heading('On every server'),
                      ],
                      _grid([
                        for (final emoji in _found)
                          IconButton(
                            key: ValueKey(emoji),
                            padding: EdgeInsets.zero,
                            tooltip: emojiName(emoji) ?? emoji,
                            onPressed: () => _choose(emoji),
                            icon: ExcludeSemantics(
                              child: Text(
                                emoji,
                                style: const TextStyle(fontSize: 24),
                              ),
                            ),
                          ),
                      ]),
                    ],
                  ),
          ),
        ],
      ),
    ),
    actions: [
      if (widget.onGifs case final onGifs?)
        TextButton(
          onPressed: () {
            Navigator.pop(context);
            onGifs();
          },
          child: const Text('GIFs'),
        ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
    ],
  );
}

/// Shows [reactions], where the app knows everyone who reacted.
Future<void> showKnownReactions(
  BuildContext context,
  List<Reaction> reactions, {
  required String ownId,
}) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('Reactions'),
    scrollable: true,
    content: SizedBox(
      width: 420,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          for (final reaction in reactions)
            for (final person in reaction.people)
              Row(
                spacing: 12,
                children: [
                  Text(reaction.emoji, style: const TextStyle(fontSize: 20)),
                  Expanded(
                    child: Text(person.id == ownId ? 'You' : person.name),
                  ),
                ],
              ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
    ],
  ),
);

/// Shows everyone who reacted to a message.
Future<void> showReactions(
  BuildContext context, {
  required Null9Api api,
  required String messageId,
  required String ownId,
  required bool mayRemove,
  EmojiList? own,
}) => showDialog<void>(
  context: context,
  builder: (_) => _People(
    api: api,
    messageId: messageId,
    ownId: ownId,
    mayRemove: mayRemove,
    own: own,
  ),
);

class _People extends StatefulWidget {
  const _People({
    required this.api,
    required this.messageId,
    required this.ownId,
    required this.mayRemove,
    required this.own,
  });

  final Null9Api api;
  final String messageId;
  final String ownId;

  /// Whether the person may remove what others added.
  final bool mayRemove;

  /// The emoji of the server.
  final EmojiList? own;

  @override
  State<_People> createState() => _PeopleState();
}

class _PeopleState extends State<_People> {
  List<Reaction>? _reactions;
  String? _problem;

  @override
  void initState() {
    super.initState();
    unawaited(_do(() async {}));
  }

  /// Does [change], then gets the list again.
  Future<void> _do(Future<void> Function() change) async {
    try {
      await change();
      final reactions = await widget.api.reactions(widget.messageId);
      if (!mounted) return;
      setState(() {
        _reactions = reactions;
        _problem = null;
      });
    } on ApiException catch (error) {
      if (mounted) setState(() => _problem = error.message);
    }
  }

  Future<void> _remove(Reaction reaction, String userId) => _do(
    () => widget.api.react(
      widget.messageId,
      reaction.emoji,
      customId: reaction.customId,
      reacted: false,
      // The caller's own when left out.
      userId: userId == widget.ownId ? null : userId,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final reactions = _reactions;
    // Built as they scroll into view, because there can be thousands.
    final rows = [
      for (final reaction in reactions ?? const <Reaction>[])
        for (final person in reaction.people) (reaction, person),
    ];
    return AlertDialog(
      title: const Text('Reactions'),
      content: SizedBox(
        width: 420,
        height: 360,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_problem case final problem?) Problem(problem),
            Expanded(
              child: rows.isEmpty
                  ? Center(
                      child: Text(
                        reactions != null
                            ? 'No reactions.'
                            : _problem == null
                            ? 'Loading…'
                            : '',
                        style: TextStyle(color: context.palette.muted),
                      ),
                    )
                  : ListView.builder(
                      itemCount: rows.length,
                      itemBuilder: (_, index) {
                        final (reaction, person) = rows[index];
                        final emoji = reaction.emoji;
                        final isOwn = person.id == widget.ownId;
                        final name = isOwn ? 'You' : person.name;
                        return Row(
                          key: ValueKey((
                            reaction.customId ?? emoji,
                            person.id,
                          )),
                          spacing: 12,
                          children: [
                            ReactionPicture(
                              reaction,
                              own: widget.own,
                              size: 20,
                            ),
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 12,
                                ),
                                child: Text(name),
                              ),
                            ),
                            if (isOwn || widget.mayRemove)
                              IconButton(
                                tooltip: isOwn
                                    ? 'Take back $emoji'
                                    : 'Remove $emoji from $name',
                                icon: const Icon(Icons.close),
                                onPressed: () =>
                                    unawaited(_remove(reaction, person.id)),
                              ),
                          ],
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
