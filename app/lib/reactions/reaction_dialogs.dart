import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../screens/parts.dart';
import '../theme/palette.dart';
import 'emoji.dart';

/// Has the person choose an emoji. Answers null if they closed it.
Future<String?> chooseEmoji(
  BuildContext context, {
  String title = 'Add a reaction',
}) => showDialog<String>(
  context: context,
  builder: (_) => _Chooser(title: title),
);

class _Chooser extends StatefulWidget {
  const _Chooser({required this.title});

  final String title;

  @override
  State<_Chooser> createState() => _ChooserState();
}

class _ChooserState extends State<_Chooser> {
  List<String> _found = findEmoji('');

  void _choose(String emoji) => Navigator.pop(context, emoji);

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
            autofocus: true,
            decoration: const InputDecoration(
              hintText: 'Search, or type any emoji',
            ),
            onChanged: (text) => setState(() => _found = findEmoji(text)),
            onSubmitted: (_) {
              if (_found.firstOrNull case final first?) _choose(first);
            },
          ),
          Expanded(
            child: _found.isEmpty
                ? const Center(child: Text('Nothing found.'))
                : GridView.extent(
                    maxCrossAxisExtent: 52,
                    children: [
                      for (final emoji in _found)
                        IconButton(
                          key: ValueKey(emoji),
                          tooltip: emojiName(emoji) ?? emoji,
                          onPressed: () => _choose(emoji),
                          icon: ExcludeSemantics(
                            child: Text(
                              emoji,
                              style: const TextStyle(fontSize: 24),
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    ),
    actions: [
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
}) => showDialog<void>(
  context: context,
  builder: (_) => _People(
    api: api,
    messageId: messageId,
    ownId: ownId,
    mayRemove: mayRemove,
  ),
);

class _People extends StatefulWidget {
  const _People({
    required this.api,
    required this.messageId,
    required this.ownId,
    required this.mayRemove,
  });

  final Null9Api api;
  final String messageId;
  final String ownId;

  /// Whether the person may remove what others added.
  final bool mayRemove;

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

  Future<void> _remove(String emoji, String userId) => _do(
    () => widget.api.react(
      widget.messageId,
      emoji,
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
        for (final person in reaction.people) (reaction.emoji, person),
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
                        final (emoji, person) = rows[index];
                        final isOwn = person.id == widget.ownId;
                        final name = isOwn ? 'You' : person.name;
                        return Row(
                          key: ValueKey((emoji, person.id)),
                          spacing: 12,
                          children: [
                            Text(emoji, style: const TextStyle(fontSize: 20)),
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
                                    unawaited(_remove(emoji, person.id)),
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
