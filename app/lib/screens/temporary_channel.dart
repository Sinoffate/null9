import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../permissions/names.dart';
import '../permissions/parts.dart';
import '../permissions/ranks.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'call_places.dart';
import 'menu_parts.dart';
import 'parts.dart';

const _permission = 'make_temporary_channels';

bool mayMakeTemporary(Group group) => group.permissions.contains(_permission);

/// Makes a temporary channel in [group]. [onOpen] shows it if this person goes there.
Future<void> showTemporaryWindow(
  BuildContext context,
  Session session,
  Group group, {
  required ValueChanged<Channel> onOpen,
}) => showCallWindow(
  context,
  _MakeWindow(
    session: session,
    choices: TemporaryChoices.first(session, groupId: group.id)!,
    onOpen: onOpen,
  ),
);

extension TemporaryWords on Temporary {
  /// Such as "2 of 5 people". Null for an empty channel without a limit.
  String? placesText(int people) => switch (maxPeople) {
    final most? => '$people of ${peopleText(most)}',
    null => people == 0 ? null : peopleText(people),
  };
}

/// Says that a channel goes away, and how many people and places it has.
class TemporarySign extends StatelessWidget {
  const TemporarySign(this.temporary, {super.key, required this.people});

  final Temporary temporary;
  final int people;

  @override
  Widget build(BuildContext context) {
    final colour = context.palette.listMuted;
    final places = temporary.maxPeople == null
        ? temporary.placesText(people)
        : '$people of ${temporary.maxPeople}';
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 5,
      children: [
        Icon(Icons.schedule, size: 14, color: colour),
        Flexible(
          child: Text(
            ['Temporary', ?places].join(', '),
            style: TextStyle(fontSize: 13, color: colour),
          ),
        ),
      ],
    );
  }
}

/// What someone picks for a temporary channel, besides its name.
class TemporaryChoices extends ChangeNotifier {
  TemporaryChoices._(this._groupId);

  /// Null for someone who may not make one anywhere. Prefers [groupId].
  static TemporaryChoices? first(Session session, {String? groupId}) {
    final groups = groupsOf(session);
    if (groups.isEmpty) return null;
    return TemporaryChoices._(
      groups.any((group) => group.id == groupId) ? groupId! : groups.first.id,
    );
  }

  static List<Group> groupsOf(Session session) => [
    for (final group in session.server?.groups ?? const <Group>[])
      if (mayMakeTemporary(group)) group,
  ];

  String get groupId => _groupId;
  String _groupId;
  set groupId(String id) {
    _groupId = id;
    notifyListeners();
  }

  int? get maxPeople => _maxPeople;
  int? _maxPeople = 5;
  set maxPeople(int? most) {
    _maxPeople = most;
    notifyListeners();
  }

  bool get goesThere => _goesThere;
  bool _goesThere = true;
  set goesThere(bool goes) {
    _goesThere = goes;
    notifyListeners();
  }

  /// Makes it, and then goes there if that was chosen. Why joining failed shows in the app
  /// itself, because the channel is there by then.
  Future<void> make(
    Session session,
    String name, {
    required VoidCallback onMade,
    required ValueChanged<Channel> onOpen,
  }) async {
    final made = await session.makeTemporaryChannel(
      name,
      groupId: _groupId,
      maxPeople: _maxPeople,
    );
    onMade();
    if (made == null || !_goesThere || !made.may('connect')) return;
    onOpen(made);
    unawaited(session.joinCall(made));
  }
}

/// The fields for [choices].
class TemporaryChoicesPicker extends StatelessWidget {
  const TemporaryChoicesPicker({
    super.key,
    required this.session,
    required this.choices,
    this.hasGroups = false,
  });

  final Session session;
  final TemporaryChoices choices;

  /// Whether the group can be changed.
  final bool hasGroups;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([choices, session]),
    builder: (context, _) {
      final groups = TemporaryChoices.groupsOf(session);
      final group = groups
          .where((group) => group.id == choices.groupId)
          .firstOrNull;
      final call = session.callChannel;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          if (hasGroups)
            DropdownButtonFormField<String>(
              // The groups can change while this is open.
              key: ValueKey(groups.map((group) => group.id).join(' ')),
              initialValue: group?.id,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Group'),
              items: [
                for (final group in groups)
                  DropdownMenuItem(
                    value: group.id,
                    child: Text(
                      session.pathOf(group),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (id) => choices.groupId = id!,
            ),
          _LimitPicker(
            value: choices.maxPeople,
            onChanged: (most) => choices.maxPeople = most,
          ),
          Muted(
            'People who can see the voice channels in '
            '${group?.name ?? 'the group'} can see and join this one. You can '
            'rename it and change how many fit.',
            size: 15,
          ),
          if (group?.permissions.contains('connect') ?? false)
            Material(
              type: MaterialType.transparency,
              child: CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: choices.goesThere,
                onChanged: (goes) => choices.goesThere = goes!,
                title: Text(
                  call == null
                      ? 'Go there now'
                      : 'Go there now. You will leave ${call.name}',
                ),
              ),
            ),
        ],
      );
    },
  );
}

class _LimitPicker extends StatelessWidget {
  const _LimitPicker({required this.value, required this.onChanged});

  final int? value;
  final ValueChanged<int?> onChanged;

  @override
  Widget build(BuildContext context) {
    final sizes = {2, 3, 4, 5, 6, 8, 10, 15, 20, 25, 50, 100, ?value}.toList()
      ..sort();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        const ExcludeSemantics(
          child: Text('How many people fit', style: TextStyle(fontSize: 15)),
        ),
        Semantics(
          label: 'How many people fit',
          child: DropdownButtonFormField<int?>(
            initialValue: value,
            isExpanded: true,
            items: [
              for (final size in sizes)
                DropdownMenuItem(value: size, child: Text(peopleText(size))),
              const DropdownMenuItem(value: null, child: Text('No limit')),
            ],
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}

class _MakeWindow extends StatefulWidget {
  const _MakeWindow({
    required this.session,
    required this.choices,
    required this.onOpen,
  });

  final Session session;
  final TemporaryChoices choices;
  final ValueChanged<Channel> onOpen;

  @override
  State<_MakeWindow> createState() => _MakeWindowState();
}

class _MakeWindowState extends State<_MakeWindow> {
  final _name = TextEditingController();
  bool _isBusy = false;
  String? _problem;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _make() async {
    if (_isBusy) return;
    final name = _name.text.trim();
    if (name.isEmpty) {
      return setState(() => _problem = 'Give the channel a name.');
    }
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      await widget.choices.make(
        widget.session,
        name,
        onMade: () {
          if (mounted) Navigator.pop(context);
        },
        onOpen: widget.onOpen,
      );
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _problem = error.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) => CallWindow(
    title: 'Make a temporary channel',
    close: 'Cancel',
    actions: [
      FilledButton(
        onPressed: _isBusy ? null : _make,
        child: const Text('Make channel'),
      ),
    ],
    children: [
      const Text(
        'A voice channel that goes away 5 minutes after the last person leaves.',
        style: TextStyle(fontSize: 16, height: 1.5),
      ),
      LabelledField(
        label: 'Name',
        hint: 'For example, Match 3',
        controller: _name,
        autofocus: true,
        isEnabled: !_isBusy,
        onSubmitted: _make,
      ),
      TemporaryChoicesPicker(session: widget.session, choices: widget.choices),
      if (_problem case final problem?) Problem(problem),
    ],
  );
}

/// What its maker, or someone who manages it, can change about a temporary channel. Empty for
/// others and for other channels.
List<MenuAction> temporaryChanges(
  BuildContext context,
  Session session,
  Channel channel,
) {
  final temporary = channel.temporary;
  final isMaker =
      temporary?.madeBy == session.account.id && channel.may(_permission);
  if (temporary == null || !(isMaker || channel.may('manage_channels'))) {
    return const [];
  }
  return [
    MenuAction(
      Icons.edit_outlined,
      'Rename',
      () => askName(
        context,
        session,
        title: 'Rename ${channel.name}',
        label: 'Name',
        action: 'Save',
        initial: channel.name,
        onName: (name) async {
          await session.api.renameTemporaryChannel(channel.id, name);
          await session.reload();
        },
      ),
    ),
    MenuAction(
      Icons.group_outlined,
      'How many people fit',
      () => showDialog<void>(
        context: context,
        builder: (_) => _LimitDialog(session: session, channel: channel),
      ),
    ),
  ];
}

/// The button for [temporaryChanges]. Shows nothing where there are none.
class TemporaryChannelMenu extends StatelessWidget {
  const TemporaryChannelMenu({
    super.key,
    required this.session,
    required this.channel,
  });

  final Session session;
  final Channel channel;

  @override
  Widget build(BuildContext context) {
    final changes = temporaryChanges(context, session, channel);
    if (changes.isEmpty) return const SizedBox.shrink();
    return MenuAnchor(
      menuChildren: [for (final change in changes) MenuRow.of(change)],
      builder: (context, menu, _) => IconButton(
        tooltip: 'Options for ${channel.name}',
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        icon: const Icon(Icons.more_horiz),
      ),
    );
  }
}

class _LimitDialog extends StatefulWidget {
  const _LimitDialog({required this.session, required this.channel});

  final Session session;
  final Channel channel;

  @override
  State<_LimitDialog> createState() => _LimitDialogState();
}

class _LimitDialogState extends State<_LimitDialog> {
  late int? _maxPeople = widget.channel.temporary!.maxPeople;

  @override
  Widget build(BuildContext context) => ActionDialog(
    session: widget.session,
    title: 'How many people fit in ${widget.channel.name}',
    action: 'Save',
    onAction: () async {
      await widget.session.api.limitTemporaryChannel(
        widget.channel.id,
        _maxPeople,
      );
      await widget.session.reload();
    },
    children: [
      _LimitPicker(
        value: _maxPeople,
        onChanged: (most) => setState(() => _maxPeople = most),
      ),
      const Muted('A lower limit takes nobody out.', size: 15),
    ],
  );
}
