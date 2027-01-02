import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../profiles/person_picture.dart';
import '../screens/menu_parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'task_words.dart';

/// Someone who can have a task. Null stands for nobody.
typedef TaskPerson = ({String id, String name})?;

/// Asks who does a task, of those who can see [channel]. The server refuses anyone else.
class PersonField extends StatefulWidget {
  const PersonField({
    super.key,
    required this.session,
    required this.channel,
    required this.person,
    required this.onChosen,
    this.caption,
    this.label = 'Who does it',
    this.allowsNobody = true,
  });

  final Session session;

  /// Null for everyone on the server on screen.
  final Channel? channel;
  final TaskPerson person;

  /// Null while nobody can be chosen.
  final ValueChanged<TaskPerson>? onChosen;

  /// Stands in front of the name, where the field has no label above it.
  final String? caption;

  /// What a screen reader calls it without a [caption].
  final String label;
  final bool allowsNobody;

  @override
  State<PersonField> createState() => _PersonFieldState();
}

class _PersonFieldState extends State<PersonField> {
  final _menu = MenuController();
  final _search = TextEditingController();

  /// From this many people on, there is a field to look for a name.
  static const _many = 8;

  @override
  void initState() {
    super.initState();
    if (widget.channel case final channel?) {
      widget.session.channelPeople.show(channel.id);
    }
  }

  @override
  void dispose() {
    if (widget.channel case final channel?) {
      widget.session.channelPeople.hide(channel.id);
    }
    _search.dispose();
    super.dispose();
  }

  void _choose(TaskPerson person) {
    _menu.close();
    widget.onChosen?.call(person);
  }

  Widget _row(Member member) {
    final isOwn = member.id == widget.session.account.id;
    return MenuItemButton(
      key: ValueKey(member.id),
      leadingIcon: PersonPicture(
        id: member.id,
        name: member.displayName,
        size: 22,
        takesFocus: false,
      ),
      onPressed: () => _choose((id: member.id, name: member.displayName)),
      child: Text(
        isOwn ? '${member.displayName}, you' : member.displayName,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  List<Widget> _choices() {
    final session = widget.session;
    final channel = widget.channel;
    final seers = channel == null ? null : session.channelPeople.of(channel.id);
    final isLoading = channel != null && seers == null;
    final ownId = session.account.id;
    final all = [
      for (final member in session.members)
        if (channel == null ||
            (seers?.contains(member.id) ?? member.id == ownId))
          member,
    ]..sort((a, b) => a.id == ownId ? -1 : (b.id == ownId ? 1 : 0));
    final wanted = _search.text.trim().toLowerCase();
    final found = [
      for (final member in all)
        if (member.displayName.toLowerCase().contains(wanted) ||
            member.username.toLowerCase().contains(wanted))
          member,
    ];
    return [
      if (all.length >= _many) ...[
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Semantics(
            label: 'Look for a name',
            child: TextField(
              controller: _search,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) {
                if (found.firstOrNull case final first? when wanted != '') {
                  _choose((id: first.id, name: first.displayName));
                }
              },
              decoration: const InputDecoration(
                hintText: 'Look for a name',
                isDense: true,
                suffixIcon: Icon(Icons.search, size: 18),
              ),
            ),
          ),
        ),
      ],
      if (widget.allowsNobody) ...[
        MenuRow(
          icon: Icons.person_off_outlined,
          text: 'Nobody',
          onPressed: () => _choose(null),
        ),
        const MenuLine(),
      ],
      for (final member in found) _row(member),
      if (isLoading || found.isEmpty)
        Padding(
          padding: const EdgeInsets.all(10),
          child: Text(
            channel == null
                ? 'Nobody here has this name.'
                : seers != null
                ? 'Nobody who can see ${channel.name} has this name.'
                : session.channelPeople.hasFailed(channel.id)
                ? 'The others could not be loaded.'
                : 'Loading the others…',
            style: TextStyle(fontSize: 14, color: context.palette.muted),
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session.channelPeople,
    builder: (context, _) {
      final person = widget.person;
      final name = person == null
          ? 'Nobody'
          : person.id == widget.session.account.id && widget.caption == null
          ? '${person.name}, you'
          : person.name;
      return FieldMenu(
        controller: _menu,
        onOpen: _search.clear,
        label: widget.caption ?? widget.label,
        value: name,
        caption: widget.caption,
        picture: person == null || widget.caption != null
            ? null
            : PersonPicture(
                id: person.id,
                name: person.name,
                size: 24,
                takesFocus: false,
              ),
        isEnabled: widget.onChosen != null,
        children: _choices(),
      );
    },
  );
}

/// Asks by which day a task is to be done.
class DayField extends StatelessWidget {
  const DayField({super.key, required this.day, required this.onChosen});

  final DateTime? day;

  /// Null while no day can be chosen.
  final ValueChanged<DateTime?>? onChosen;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final day = this.day;
    void choose(DateTime? day) => onChosen?.call(day);
    return FieldMenu(
      label: 'By',
      caption: 'By',
      value: day == null ? 'No day' : _named(day, now),
      isEnabled: onChosen != null,
      children: [
        MenuRow(
          icon: Icons.event_busy_outlined,
          text: 'No day',
          onPressed: () => choose(null),
        ),
        for (final close in closeDays(now))
          MenuRow(
            icon: Icons.today_outlined,
            text: _named(close, now),
            onPressed: () => choose(close),
          ),
        MenuRow(
          icon: Icons.calendar_month_outlined,
          text: 'Another day…',
          onPressed: () => unawaited(_pick(context, day, choose)),
        ),
      ],
    );
  }
}

String _named(DateTime day, DateTime now) {
  final name = dayName(day, now);
  return '${name[0].toUpperCase()}${name.substring(1)}';
}

Future<void> _pick(
  BuildContext context,
  DateTime? day,
  ValueChanged<DateTime?> onChosen,
) async {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final picked = await showDatePicker(
    context: context,
    initialDate: day == null || day.isBefore(today) ? today : day,
    firstDate: today,
    lastDate: DateTime(now.year + 5, now.month, now.day),
    helpText: 'To be done by',
  );
  if (picked != null) onChosen(picked);
}

/// The same choice as [DayField], with the days side by side.
class DayChips extends StatelessWidget {
  const DayChips({super.key, required this.day, required this.onChosen});

  final DateTime? day;

  /// Null while no day can be chosen.
  final ValueChanged<DateTime?>? onChosen;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final close = closeDays(now);
    final day = this.day;
    final isOther = day != null && !close.contains(day);
    Widget chip(
      String text, {
      required bool isOn,
      required VoidCallback pick,
    }) => PickChip(
      text: text,
      isOn: isOn,
      onPressed: onChosen == null ? null : pick,
    );
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        chip('No day', isOn: day == null, pick: () => onChosen!(null)),
        for (final one in close)
          chip(_named(one, now), isOn: day == one, pick: () => onChosen!(one)),
        chip(
          isOther ? _named(day, now) : 'Another day…',
          isOn: isOther,
          pick: () => unawaited(_pick(context, day, onChosen!)),
        ),
      ],
    );
  }
}

/// One of several choices, of which one is on.
class PickChip extends StatelessWidget {
  const PickChip({
    super.key,
    required this.text,
    required this.isOn,
    required this.onPressed,
  });

  final String text;
  final bool isOn;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: isOn,
    child: OutlinedButton(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 40),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        side: isOn
            ? BorderSide(color: context.palette.warning, width: 2)
            : null,
        textStyle: TextStyle(
          fontFamily: context.palette.font,
          fontSize: 15,
          fontWeight: isOn ? FontWeight.bold : FontWeight.normal,
        ),
      ),
      onPressed: onPressed,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          if (isOn) const Icon(Icons.check, size: 16),
          Flexible(child: Text(text)),
        ],
      ),
    ),
  );
}

/// A field that opens a menu.
class FieldMenu extends StatelessWidget {
  const FieldMenu({
    super.key,
    this.controller,
    this.onOpen,
    required this.label,
    required this.value,
    this.caption,
    this.picture,
    required this.isEnabled,
    required this.children,
  });

  final MenuController? controller;
  final VoidCallback? onOpen;

  /// What a screen reader calls it.
  final String label;
  final String value;
  final String? caption;
  final Widget? picture;
  final bool isEnabled;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return MenuAnchor(
      // Otherwise long names run out of the menu.
      crossAxisUnconstrained: false,
      controller: controller,
      onOpen: onOpen,
      style: const MenuStyle(
        maximumSize: WidgetStatePropertyAll(Size(320, 340)),
      ),
      menuChildren: children,
      builder: (context, menu, _) => Semantics(
        label: label,
        value: value,
        button: true,
        enabled: isEnabled,
        excludeSemantics: true,
        onTap: !isEnabled
            ? null
            : () => menu.isOpen ? menu.close() : menu.open(),
        child: OutlinedButton(
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            minimumSize: const Size(48, 44),
            textStyle: TextStyle(fontFamily: palette.font, fontSize: 16),
          ),
          onPressed: !isEnabled
              ? null
              : () => menu.isOpen ? menu.close() : menu.open(),
          child: Row(
            spacing: 8,
            children: [
              if (caption case final caption?)
                Text(
                  caption,
                  style: TextStyle(fontSize: 14, color: palette.muted),
                ),
              ?picture,
              Expanded(
                child: Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const Icon(Icons.expand_more, size: 20),
            ],
          ),
        ),
      ),
    );
  }
}

/// Lets no more characters in than a task can have, counted as the server does.
class TaskLimit extends TextInputFormatter {
  const TaskLimit(this.most);

  final int most;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) => newValue.text.runes.length > most ? oldValue : newValue;
}
