import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../profiles/person_picture.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'models.dart';
import 'ranks.dart';

/// What went wrong, and who or what was in the way if the server said.
String problemText(Session session, ApiException error) {
  final subject = switch (error) {
    ApiException(:final roleId?) => Subject.role(roleId),
    ApiException(:final userId?) => Subject.person(userId),
    _ => null,
  };
  if (subject == null) return error.message;
  return '${error.message} In the way: ${session.nameOfSubject(subject)}.';
}

/// Does something and loads the server again, or shows why it did not work out.
Future<bool> attempt(
  BuildContext context,
  Session session,
  Future<void> Function() action,
) => attemptWith(ScaffoldMessenger.of(context), session, action);

/// The same, for what outlives the widget that starts it.
Future<bool> attemptWith(
  ScaffoldMessengerState messenger,
  Session session,
  Future<void> Function() action,
) async {
  try {
    await action();
    await session.reload();
    return true;
  } on ApiException catch (error) {
    messenger.showSnackBar(
      SnackBar(content: Text(problemText(session, error))),
    );
    return false;
  }
}

/// Shows something from the server, and loads it again when [version] changes.
class Loaded<T> extends StatefulWidget {
  const Loaded({
    super.key,
    required this.load,
    required this.version,
    required this.builder,
    this.initial,
  });

  final Future<T> Function() load;
  final Object? version;

  /// Shown until the first answer, instead of saying that it is loading.
  final T? initial;

  /// Also gets a way to load it again now.
  final Widget Function(BuildContext context, T value, AsyncCallback reload)
  builder;

  @override
  State<Loaded<T>> createState() => _LoadedState<T>();
}

typedef AsyncCallback = Future<void> Function();

class _LoadedState<T> extends State<Loaded<T>> {
  (T,)? _value;
  String? _problem;
  int _attempt = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(Loaded<T> old) {
    super.didUpdateWidget(old);
    if (old.version != widget.version) unawaited(_load());
  }

  Future<void> _load() async {
    final attempt = ++_attempt;
    (T,)? value;
    String? problem;
    try {
      value = (await widget.load(),);
    } on ApiException catch (error) {
      problem = error.message;
    }
    // A later one may have answered first.
    if (!mounted || attempt != _attempt) return;
    setState(() {
      _value = value ?? _value;
      _problem = problem;
    });
  }

  (T,)? get _initial => switch (widget.initial) {
    final initial? => (initial,),
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final problem = _problem;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (problem != null)
          Note(
            text: problem,
            action: OutlinedButton(
              onPressed: () {
                setState(() => _problem = null);
                unawaited(_load());
              },
              child: const Text('Try again'),
            ),
          ),
        if (_value ?? _initial case (final value,)?)
          widget.builder(context, value, _load)
        else if (problem == null)
          const Padding(padding: EdgeInsets.all(12), child: Text('Loading…')),
      ],
    );
  }
}

/// A dialog that does one thing, and stays open with the reason if that does not
/// work out. Closes with true once it is done.
class ActionDialog extends StatefulWidget {
  const ActionDialog({
    super.key,
    required this.session,
    required this.title,
    required this.children,
    this.action,
    this.onAction,
    this.isHarmful = false,
    this.cancel = 'Cancel',
    this.width = 480,
  });

  final Session session;
  final String title;
  final double width;
  final List<Widget> children;

  /// Null for a window without anything to do.
  final String? action;

  /// Throws a [FormatException] for something the person should fix first.
  /// Null while there is nothing to do yet.
  final Future<void> Function()? onAction;
  final bool isHarmful;
  final String cancel;

  @override
  State<ActionDialog> createState() => _ActionDialogState();
}

class _ActionDialogState extends State<ActionDialog> {
  bool _isBusy = false;
  String? _problem;

  Future<void> _act() async {
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      await widget.onAction!();
      if (mounted) Navigator.pop(context, true);
      return;
    } on FormatException catch (error) {
      _problem = error.message;
    } on ApiException catch (error) {
      _problem = problemText(widget.session, error);
    }
    if (mounted) setState(() => _isBusy = false);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AlertDialog(
      title: Text(widget.title),
      scrollable: true,
      content: SizedBox(
        width: widget.width,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            ...widget.children,
            if (_problem case final problem?) Problem(problem),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(widget.cancel),
        ),
        if (widget.action case final action?)
          FilledButton(
            style: widget.isHarmful
                ? FilledButton.styleFrom(
                    backgroundColor: palette.leave,
                    foregroundColor: palette.onLeave,
                  )
                : null,
            onPressed: _isBusy || widget.onAction == null ? null : _act,
            child: Text(action),
          ),
      ],
    );
  }
}

/// Asks before doing something. True once it is done.
Future<bool> askFirst(
  BuildContext context,
  Session session, {
  required String title,
  required String text,
  required String action,
  required Future<void> Function() onAction,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) => ActionDialog(
        session: session,
        title: title,
        action: action,
        onAction: onAction,
        isHarmful: true,
        children: [Text(text, style: const TextStyle(fontSize: 16))],
      ),
    ) ??
    false;

/// Asks for a name. True once [onName] is done with it.
Future<bool> askName(
  BuildContext context,
  Session session, {
  required String title,
  required String label,
  required String action,
  String initial = '',
  int? longest,
  required Future<void> Function(String name) onName,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) => _NameDialog(
        session: session,
        title: title,
        label: label,
        action: action,
        initial: initial,
        longest: longest,
        onName: onName,
      ),
    ) ??
    false;

class _NameDialog extends StatefulWidget {
  const _NameDialog({
    required this.session,
    required this.title,
    required this.label,
    required this.action,
    required this.initial,
    required this.longest,
    required this.onName,
  });

  final Session session;
  final String title;
  final String label;
  final String action;
  final String initial;
  final int? longest;
  final Future<void> Function(String name) onName;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _name = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ActionDialog(
    session: widget.session,
    title: widget.title,
    action: widget.action,
    onAction: () {
      final name = _name.text.trim();
      if (name.isEmpty) throw const FormatException('Type a name first.');
      return widget.onName(name);
    },
    children: [
      LabelledField(
        label: widget.label,
        controller: _name,
        autofocus: true,
        longest: widget.longest,
      ),
    ],
  );
}

/// Lets the person choose someone from the server. Null if they do not.
Future<String?> pickPerson(
  BuildContext context,
  Session session, {
  required String title,
  bool Function(String userId)? where,
}) => showDialog<String>(
  context: context,
  builder: (_) => _PersonPicker(
    session: session,
    title: title,
    where: where ?? (_) => true,
  ),
);

class _PersonPicker extends StatefulWidget {
  const _PersonPicker({
    required this.session,
    required this.title,
    required this.where,
  });

  final Session session;
  final String title;
  final bool Function(String userId) where;

  @override
  State<_PersonPicker> createState() => _PersonPickerState();
}

class _PersonPickerState extends State<_PersonPicker> {
  final _search = TextEditingController();
  late final _people = [
    for (final member in widget.session.members)
      if (widget.where(member.id)) member,
  ];

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final wanted = _search.text.trim().toLowerCase();
    final found = [
      for (final member in _people)
        if (member.displayName.toLowerCase().contains(wanted) ||
            member.username.contains(wanted))
          member,
    ];
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 420,
        height: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            LabelledField(
              label: 'Find by name',
              controller: _search,
              autofocus: true,
              onChanged: (_) => setState(() {}),
            ),
            Expanded(
              child: found.isEmpty
                  ? const Text('Nobody to choose.')
                  : ListView(
                      children: [
                        for (final member in found)
                          PickRow(
                            title: member.displayName,
                            detail: member.username,
                            leading: PersonPicture(
                              id: member.id,
                              name: member.displayName,
                              size: 28,
                            ),
                            onTap: () => Navigator.pop(context, member.id),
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
}

/// A row that can be chosen, in the list of roles and people.
class PickRow extends StatelessWidget {
  const PickRow({
    super.key,
    required this.title,
    required this.leading,
    required this.onTap,
    this.detail,
    this.isSelected = false,
    this.trailing = const [],
  });

  final String title;
  final String? detail;
  final Widget leading;
  final bool isSelected;
  final VoidCallback onTap;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Material(
      color: isSelected ? palette.panel : Colors.transparent,
      borderRadius: palette.corners,
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              button: true,
              selected: isSelected,
              child: InkWell(
                borderRadius: palette.corners,
                onTap: onTap,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    child: Row(
                      spacing: 12,
                      children: [
                        leading,
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                title,
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: isSelected
                                      ? FontWeight.bold
                                      : null,
                                ),
                              ),
                              if (detail case final detail?) Muted(detail),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          ...trailing,
        ],
      ),
    );
  }
}

/// Small print.
class Muted extends StatelessWidget {
  const Muted(this.text, {super.key, this.size = 14});

  final String text;
  final double size;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(fontSize: size, color: context.palette.muted),
  );
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text(text, style: context.palette.heading(20)),
  );
}

/// One permission, with what to do about it beside it, or below it when there is
/// little room.
class PermissionRow extends StatelessWidget {
  const PermissionRow({
    super.key,
    required this.title,
    required this.control,
    this.detail,
    this.keepsBeside = false,
    this.isOpen,
    this.onOpen,
  });

  final String title;
  final String? detail;
  final Widget? control;

  /// Whether what belongs to this row is shown below it. Null if there is nothing to show.
  final bool? isOpen;
  final VoidCallback? onOpen;

  /// For a control that is small enough to always fit.
  final bool keepsBeside;

  @override
  Widget build(BuildContext context) {
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        if (detail case final detail?) Muted(detail),
      ],
    );
    final about = switch (isOpen) {
      null => text,
      final isOpen => Semantics(
        button: true,
        expanded: isOpen,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: context.palette.corners,
            onTap: onOpen,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Row(
                spacing: 8,
                children: [
                  Icon(
                    isOpen ? Icons.expand_more : Icons.chevron_right,
                    size: 20,
                    color: context.palette.muted,
                  ),
                  Expanded(child: text),
                ],
              ),
            ),
          ),
        ),
      ),
    };
    final control = this.control;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      constraints: const BoxConstraints(minHeight: 56),
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: context.palette.line)),
      ),
      child: LayoutBuilder(
        builder: (context, box) => control == null
            ? about
            : keepsBeside || box.maxWidth >= 520
            ? Row(
                spacing: 16,
                children: [
                  Expanded(child: about),
                  control,
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [about, control],
              ),
      ),
    );
  }
}

extension SettingLooks on Setting {
  (IconData, String, String) get _words => switch (this) {
    Setting.deny => (Icons.close, 'Deny', 'Denied'),
    Setting.notSet => (Icons.remove, 'Not set', 'Not set'),
    Setting.allow => (Icons.check, 'Allow', 'Allowed'),
  };

  IconData get icon => _words.$1;
  String get verb => _words.$2;
  String get result => _words.$3;
}

/// Deny, not set or allow, each with a word and an icon.
class SettingPicker extends StatelessWidget {
  const SettingPicker({
    super.key,
    required this.about,
    required this.value,
    required this.onChanged,
  });

  /// The permission, for screen readers.
  final String about;

  /// Null when several permissions differ.
  final Setting? value;
  final ValueChanged<Setting> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: palette.panel,
        borderRadius: palette.corners,
      ),
      // Large text may need a second line.
      child: Wrap(
        children: [
          for (final setting in Setting.values)
            _option(palette, setting, isChosen: setting == value),
        ],
      ),
    );
  }

  Widget _option(Palette palette, Setting setting, {required bool isChosen}) {
    final (back, front) = !isChosen
        ? (Colors.transparent, palette.muted)
        : switch (setting) {
            Setting.deny => (palette.leave, palette.onLeave),
            Setting.notSet => (palette.selection, palette.listText),
            Setting.allow => (palette.text, palette.main),
          };
    return Semantics(
      label: '$about: ${setting.verb}',
      inMutuallyExclusiveGroup: true,
      checked: isChosen,
      excludeSemantics: true,
      onTap: () => onChanged(setting),
      child: Material(
        color: back,
        borderRadius: palette.corners,
        child: InkWell(
          borderRadius: palette.corners,
          onTap: () => onChanged(setting),
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [
                Icon(setting.icon, size: 16, color: front),
                Text(
                  setting.verb,
                  style: TextStyle(
                    fontSize: 15,
                    color: front,
                    fontWeight: isChosen ? FontWeight.bold : null,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A word with an icon, for a setting that cannot be changed here.
class SettingSign extends StatelessWidget {
  const SettingSign(this.setting, {super.key});

  final Setting setting;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 8,
    children: [
      Icon(setting.icon, size: 18),
      Text(
        setting.result,
        style: TextStyle(
          fontSize: 16,
          fontWeight: setting == Setting.notSet ? null : FontWeight.bold,
        ),
      ),
    ],
  );
}

/// A list with one of its entries open beside it. Shows one of the two when
/// there is little room.
class ListAndDetail extends StatelessWidget {
  const ListAndDetail({
    super.key,
    required this.list,
    required this.detail,
    required this.isDetailChosen,
    required this.backText,
    required this.onBack,
  });

  final Widget list;
  final Widget? detail;

  /// Whether the person chose the entry, instead of it being the first.
  final bool isDetailChosen;
  final String backText;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      if (box.maxWidth >= 760) {
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 28,
          children: [
            SizedBox(width: 280, child: list),
            Expanded(child: detail ?? const SizedBox.shrink()),
          ],
        );
      }
      if (!isDetailChosen || detail == null) return list;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextButton.icon(
            onPressed: onBack,
            icon: const Icon(Icons.arrow_back),
            label: Text(backText),
          ),
          const SizedBox(height: 8),
          SizedBox(width: double.infinity, child: detail),
        ],
      );
    },
  );
}
