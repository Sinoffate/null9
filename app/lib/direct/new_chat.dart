import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../permissions/names.dart';
import '../profiles/person_picture.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'direct_messages.dart';
import 'direct_parts.dart';
import 'direct_words.dart';

/// Chooses who a new conversation is with, and brings it on screen.
Future<void> showNewChat(BuildContext context, Session session) async {
  final direct = session.readyDirect;
  if (direct == null) return;
  final chat = await showDialog<DirectChat>(
    context: context,
    builder: (_) => _NewChat(session: session, direct: direct),
  );
  if (chat != null) session.showChat(chat);
}

class _NewChat extends StatefulWidget {
  const _NewChat({required this.session, required this.direct});

  final Session session;
  final DirectMessages direct;

  @override
  State<_NewChat> createState() => _NewChatState();
}

class _NewChatState extends State<_NewChat> {
  final _name = TextEditingController();
  Set<String> _chosen = const {};

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  String _nameOf(String id) => widget.session.currentNameOf(id) ?? 'Someone';

  void _start() => Navigator.pop(
    context,
    _chosen.length == 1
        ? widget.direct.chatWith(_chosen.single)
        : widget.direct.newGroup(_chosen, name: _name.text.trim()),
  );

  @override
  Widget build(BuildContext context) => PeopleWindow(
    session: widget.session,
    title: 'New conversation',
    chosen: _chosen,
    most: mostInGroup - 1,
    onChanged: (chosen) => setState(() => _chosen = chosen),
    action: switch (_chosen.length) {
      0 => 'Write',
      1 => 'Write to ${_nameOf(_chosen.single)}',
      final count => 'Start a group of ${count + 1}',
    },
    onAction: _chosen.isEmpty ? null : _start,
    below: [
      if (_chosen.length > 1) ...[
        LabelledField(
          label: 'Name of the group, if you like',
          hint: listed(_chosen.map(_nameOf)),
          controller: _name,
          longest: longestGroupName,
          onSubmitted: _start,
        ),
        Text(
          'Up to $mostInGroup people. Whoever is added later reads only what '
          'comes after that.',
          style: TextStyle(fontSize: 14, color: context.palette.muted),
        ),
      ],
    ],
  );
}

/// Chooses more people for [chat].
Future<void> showAddPeople(
  BuildContext context,
  Session session,
  DirectChat chat,
) => showDialog<void>(
  context: context,
  builder: (_) => _AddPeople(session: session, chat: chat),
);

class _AddPeople extends StatefulWidget {
  const _AddPeople({required this.session, required this.chat});

  final Session session;
  final DirectChat chat;

  @override
  State<_AddPeople> createState() => _AddPeopleState();
}

class _AddPeopleState extends State<_AddPeople> {
  Set<String> _chosen = const {};
  bool _isBusy = false;

  Future<void> _add() async {
    setState(() => _isBusy = true);
    final isDone = await tryDirect(context, () => widget.chat.add(_chosen));
    if (!mounted) return;
    if (isDone) return Navigator.pop(context);
    setState(() => _isBusy = false);
  }

  @override
  Widget build(BuildContext context) => PeopleWindow(
    session: widget.session,
    title: 'Add someone',
    without: {for (final person in widget.chat.others) person.id},
    chosen: _chosen,
    most: mostInGroup - 1 - widget.chat.others.length,
    onChanged: (chosen) => setState(() => _chosen = chosen),
    action: _chosen.isEmpty ? 'Add' : 'Add ${peopleText(_chosen.length)}',
    onAction: _chosen.isEmpty || _isBusy ? null : _add,
    below: [
      Text(
        'They read what is written from now on, and nothing from before.',
        style: TextStyle(fontSize: 14, color: context.palette.muted),
      ),
    ],
  );
}

/// Chooses among everyone who shares a server with the person. It does not say who can't be
/// written to, because that would tell something about them.
class PeopleWindow extends StatefulWidget {
  const PeopleWindow({
    super.key,
    required this.session,
    required this.title,
    required this.chosen,
    required this.most,
    required this.onChanged,
    required this.action,
    required this.onAction,
    this.without = const {},
    this.below = const [],
  });

  final Session session;
  final String title;
  final Set<String> chosen;

  /// How many can be chosen.
  final int most;
  final ValueChanged<Set<String>> onChanged;
  final String action;
  final VoidCallback? onAction;

  /// People to leave out.
  final Set<String> without;
  final List<Widget> below;

  @override
  State<PeopleWindow> createState() => _PeopleWindowState();
}

class _PeopleWindowState extends State<PeopleWindow> {
  final _words = TextEditingController();

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  void _toggle(String id) {
    final chosen = widget.chosen;
    widget.onChanged(
      chosen.contains(id) ? ({...chosen}..remove(id)) : {...chosen, id},
    );
  }

  Widget _row(Member person) {
    final palette = context.palette;
    final isChosen = widget.chosen.contains(person.id);
    final isFull = widget.chosen.length >= widget.most;
    return CheckboxListTile(
      key: ValueKey(person.id),
      contentPadding: const EdgeInsets.symmetric(horizontal: 10),
      shape: RoundedRectangleBorder(borderRadius: palette.corners),
      checkboxShape: const CircleBorder(),
      selected: isChosen,
      selectedTileColor: palette.selection,
      secondary: PersonPicture(
        id: person.id,
        name: person.displayName,
        size: 30,
      ),
      title: Text(person.displayName),
      subtitle: Text(
        '@${person.username}',
        style: TextStyle(fontSize: 14, color: palette.muted),
      ),
      value: isChosen,
      onChanged: isFull && !isChosen ? null : (_) => _toggle(person.id),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.session, _words]),
    builder: (context, _) {
      final palette = context.palette;
      final session = widget.session;
      final words = _words.text.trim().toLowerCase();
      final everyone = [
        for (final person in session.everyone)
          if (person.id != session.account.id &&
              !widget.without.contains(person.id))
            person,
      ];
      final found = [
        for (final person in everyone)
          if (person.displayName.toLowerCase().contains(words) ||
              person.username.toLowerCase().contains(words))
            person,
      ];
      return AlertDialog(
        title: Text(widget.title),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              if (widget.chosen.isNotEmpty)
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final id in widget.chosen)
                      InputChip(
                        key: ValueKey(id),
                        label: Text(session.currentNameOf(id) ?? 'Someone'),
                        deleteButtonTooltipMessage:
                            'Leave out ${session.currentNameOf(id)}',
                        onDeleted: () => _toggle(id),
                      ),
                  ],
                ),
              Semantics(
                label: 'Find someone',
                child: TextField(
                  controller: _words,
                  autofocus: true,
                  decoration: const InputDecoration(hintText: 'Find someone'),
                  // The only one that is left is the one they mean.
                  onSubmitted: (_) {
                    if (found.length == 1) _toggle(found.single.id);
                  },
                ),
              ),
              Flexible(
                child: Material(
                  type: MaterialType.transparency,
                  child: SizedBox(
                    height: 300,
                    child: found.isEmpty
                        ? Center(
                            child: Text(
                              everyone.isEmpty
                                  ? 'Nobody else is on your servers.'
                                  : 'Nobody is called that.',
                              style: TextStyle(color: palette.muted),
                            ),
                          )
                        : ListView.builder(
                            itemCount: found.length,
                            itemBuilder: (_, index) => _row(found[index]),
                          ),
                  ),
                ),
              ),
              ...widget.below,
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(onPressed: widget.onAction, child: Text(widget.action)),
        ],
      );
    },
  );
}
