import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../permissions/names.dart';
import '../permissions/parts.dart' show Muted;

import '../screens/parts.dart';
import '../theme/theme_file.dart' show readColour;
import '../theme/palette.dart';
import 'choices.dart';
import 'plan.dart';

/// Everything that would move in, to tick or not, and everything that does not.
class MovePreview extends StatelessWidget {
  const MovePreview({super.key, required this.choices, required this.isOwner});

  final MoveChoices choices;

  /// Whether the person owns the server that it goes to.
  final bool isOwner;

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 3,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const TabBar(
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: [
            Tab(text: 'Channels'),
            Tab(text: 'Roles'),
            Tab(text: 'Left out'),
          ],
        ),
        for (final problem in choices.problems.take(2))
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Note(title: problem.title, text: problem.text),
          ),
        Expanded(
          child: TabBarView(
            children: [
              _ChannelTab(choices),
              _RoleTab(choices, isOwner: isOwner),
              _LeftOutTab(choices),
            ],
          ),
        ),
      ],
    ),
  );
}

/// One thing with a box to tick, and what to know about it.
class _Row extends StatelessWidget {
  const _Row({
    required this.name,
    required this.isOn,
    required this.onChanged,
    this.icon,
    this.colour,
    this.notes = const [],
    this.isInside = false,
    this.button,
  });

  final String name;

  /// Null for something that always comes over.
  final bool? isOn;
  final ValueChanged<bool>? onChanged;
  final IconData? icon;
  final Color? colour;
  final List<String> notes;
  final bool isInside;
  final Widget? button;

  @override
  Widget build(BuildContext context) {
    final sign = Icon(icon, size: 20, color: colour);
    // On a phone, a button beside it would leave the text too little room.
    final isNarrow = MediaQuery.sizeOf(context).width < phoneWidth;
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(name, style: const TextStyle(fontSize: 16)),
        for (final note in notes) Muted(note),
      ],
    );
    final isOn = this.isOn;
    final title = Row(
      spacing: 10,
      children: [
        sign,
        Expanded(child: text),
      ],
    );
    final row = Padding(
      padding: EdgeInsets.only(left: isInside ? 28 : 0),
      child: Row(
        children: [
          Expanded(
            child: isOn == null
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(48, 8, 0, 8),
                    child: title,
                  )
                : CheckboxListTile(
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    value: isOn,
                    onChanged: onChanged == null
                        ? null
                        : (value) => onChanged!(value ?? false),
                    title: title,
                  ),
          ),
          if (!isNarrow) ?button,
        ],
      ),
    );
    if (button == null || !isNarrow) return row;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        row,
        Padding(padding: const EdgeInsets.only(left: 66), child: button),
      ],
    );
  }
}

class _ChannelTab extends StatelessWidget {
  const _ChannelTab(this.choices);

  final MoveChoices choices;

  @override
  Widget build(BuildContext context) {
    final renamed = choices.renamed;
    final plan = choices.plan;
    List<String> unmatched(List<String> names) => [
      if (names.length == 1)
        '1 setting has no match. It is under "Left out".'
      else if (names.isNotEmpty)
        '${names.length} settings have no match. They are under "Left out".',
    ];

    List<String> newName(Object part) => [
      if (renamed.containsKey(part)) 'The old name is here already.',
    ];
    Widget row(MovedRow row, {bool isInside = false}) => _Row(
      isInside: isInside,
      isOn: choices.has(row),
      onChanged: choices.canSet(row) ? (on) => choices.set(row, on) : null,
      name: switch (row) {
        MovedChannel(:final name) => renamed[row] ?? name,
        MovedSpacer(style: SpacerStyle.line) => 'A line',
        MovedSpacer(style: SpacerStyle.gap) => 'A gap',
        MovedSpacer(:final text) => text,
      },
      icon: switch (row) {
        MovedChannel(kind: ChannelKind.text) => Icons.tag,
        MovedChannel() => Icons.volume_up_outlined,
        MovedSpacer() => Icons.horizontal_rule,
      },
      notes: switch (row) {
        final MovedChannel channel => [
          ...newName(row),
          ?choices.closedTo(channel.access, {channel.kind}),
          ...channel.notes,
          ...unmatched(channel.unmatched),
        ],
        MovedSpacer(style: SpacerStyle.heading) => const ['A heading'],
        MovedSpacer() => const [],
      },
    );
    final rows = [
      if (choices.canBeTogether) () => _Together(choices),
      for (final one in plan.rows) () => row(one),
      for (final group in plan.groups) ...[
        () => _Row(
          name: renamed[group] ?? group.name,
          icon: Icons.folder_outlined,
          isOn: choices.has(group),
          onChanged: (on) => choices.set(group, on),
          notes: [
            ...newName(group),
            ?choices.closedTo(group.access, {
              for (final one in group.rows)
                if (one is MovedChannel) one.kind,
            }),
            ...group.notes,
            ...unmatched(group.unmatched),
          ],
        ),
        for (final one in group.rows) () => row(one, isInside: true),
      ],
    ];
    return ListView.builder(
      key: const PageStorageKey('channels'),
      padding: const EdgeInsets.only(top: 8),
      itemCount: rows.length,
      itemBuilder: (_, index) => rows[index](),
    );
  }
}

/// Whether everything goes into one group, and its name.
class _Together extends StatefulWidget {
  const _Together(this.choices);

  final MoveChoices choices;

  @override
  State<_Together> createState() => _TogetherState();
}

class _TogetherState extends State<_Together> {
  late final _name = TextEditingController(text: widget.choices.together);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final choices = widget.choices;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CheckboxListTile(
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: EdgeInsets.zero,
          value: choices.isTogether,
          onChanged: (value) => choices.isTogether = value ?? false,
          title: const Text('Keep it together in one group'),
          subtitle: const Muted('The old groups go inside it.'),
        ),
        if (choices.isTogether)
          Padding(
            padding: const EdgeInsets.fromLTRB(48, 4, 0, 8),
            child: LabelledField(
              label: 'Name of the group',
              controller: _name,
              onChanged: (name) => choices.together = name,
            ),
          ),
        const Divider(),
      ],
    );
  }
}

class _RoleTab extends StatelessWidget {
  const _RoleTab(this.choices, {required this.isOwner});

  final MoveChoices choices;
  final bool isOwner;

  /// The first few of [permissions] in words.
  static String _summary(Set<String> permissions) {
    final words = _words(permissions);
    if (words.isEmpty) return 'Nothing more than everyone.';
    final [first, ...rest] = words;
    final few = [
      first,
      for (final one in rest.take(2)) one[0].toLowerCase() + one.substring(1),
    ].join(', ');
    return words.length > 3 ? '$few and ${words.length - 3} more.' : '$few.';
  }

  static List<String> _words(Set<String> permissions) => [
    for (final group in permissionGroups(hasParts: true))
      ...group.wordsFor(permissions, isHere: false),
  ];

  Future<void> _show(
    BuildContext context,
    String name,
    Set<String> permissions,
    List<String> unmatched,
  ) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(name),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            const Text(
              'May do here',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            for (final words in _words(permissions)) Text(words),
            if (permissions.isEmpty) const Muted('Nothing more than everyone'),
            if (unmatched.isNotEmpty) ...[
              const SizedBox(height: 8),
              const Text(
                'Stays off, without a match here',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              for (final name in unmatched) Muted(name),
            ],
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

  @override
  Widget build(BuildContext context) {
    final plan = choices.plan;
    final renamed = choices.renamed;
    final wereAdministrators = [
      for (final role in plan.roles)
        if (role.wasAdministrator) '"${renamed[role] ?? role.name}"',
    ];
    Widget button(String name, Set<String> permissions, List<String> without) =>
        TextButton(
          onPressed: () => _show(context, name, permissions, without),
          child: Text('What it may do', semanticsLabel: 'What $name may do'),
        );
    return ListView(
      key: const PageStorageKey('roles'),
      padding: const EdgeInsets.only(top: 12),
      children: [
        if (wereAdministrators.isNotEmpty)
          Note(
            icon: Icons.shield_outlined,
            title: 'Nobody gets full rights by moving in.',
            text: isOwner
                ? 'You are the owner here. Afterwards you can give '
                      '${listed(wereAdministrators)} full rights yourself, '
                      'under Roles.'
                : 'The owner can give ${listed(wereAdministrators)} full '
                      'rights afterwards, under Roles.',
          ),
        for (final role in plan.roles)
          _Row(
            name: renamed[role] ?? role.name,
            icon: Icons.circle,
            colour: switch (role.color) {
              final color? => readColour(color),
              null => null,
            },
            isOn: choices.has(role),
            onChanged: (on) => choices.set(role, on),
            notes: [
              if (renamed.containsKey(role)) 'The old name is here already.',
              _summary(role.permissions),
              if (role.wasAdministrator)
                'Was an administrator there. It comes over without that.',
            ],
            button: button(role.name, role.permissions, role.unmatched),
          ),
        _Row(
          name: 'Everyone',
          icon: Icons.people_outline,
          isOn: choices.server == null ? null : choices.changesEveryone,
          onChanged: (on) => choices.changesEveryone = on,
          notes: [
            _summary(plan.everyone),
            if (choices.server != null)
              'Without a tick, everyone keeps what they may do here. Where '
                  'they could do less there, what moves in stays closed.',
          ],
          button: button('Everyone', plan.everyone, plan.everyoneUnmatched),
        ),
      ],
    );
  }
}

class _LeftOutTab extends StatelessWidget {
  const _LeftOutTab(this.choices);

  final MoveChoices choices;

  static String _who(List<String> who, List<String> places) => [
    if (who.isNotEmpty) '${listed(who)}.',
    if (places.isNotEmpty)
      '${who.isEmpty ? 'Set' : 'Also set'} for '
          '${places.length > 5 ? '${places.length} channels and groups' : listed(places)}.',
  ].join(' ');

  @override
  Widget build(BuildContext context) {
    final plan = choices.plan;
    final places = choices.unmatchedPlaces;
    final rows = [
      (
        'People, messages, files and bans',
        switch (plan.source) {
          MoveSource.discord => 'Not in the template.',
          MoveSource.teamspeak => 'Null9 did not ask for them.',
        },
      ),
      for (final note in plan.notes) (null, note),
      for (final MapEntry(key: name, value: who) in choices.unmatched.entries)
        (name, _who(who, places[name] ?? const [])),
    ];
    return ListView.builder(
      key: const PageStorageKey('left out'),
      padding: const EdgeInsets.only(top: 12),
      itemCount: rows.length + 1,
      itemBuilder: (_, index) {
        if (index == 0) {
          return const Muted('What Null9 has no match for stays off.');
        }
        final (name, text) = rows[index - 1];
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (name != null)
                Text(name, style: const TextStyle(fontWeight: FontWeight.bold)),
              Text(text, style: TextStyle(color: context.palette.muted)),
            ],
          ),
        );
      },
    );
  }
}
