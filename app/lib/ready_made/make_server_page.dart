import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart' show ChannelKind;
import '../api/null9_api.dart';
import '../move_in/clean_text.dart';
import '../move_in/server_window.dart';
import '../permissions/parts.dart' show Muted, SectionTitle, problemText;
import '../screens/parts.dart';
import '../screens/server_dialogs.dart' show InviteMaker;
import '../state/session.dart';
import '../theme/palette.dart';
import '../theme/theme_file.dart' show readColour;
import 'patterns.dart';
import 'ready_choices.dart';

/// Asks what a new server is for, shows all that it starts with, and makes it.
Future<void> showMakeServer(
  BuildContext context,
  Session session, {

  /// Takes the place of the window that is open.
  bool replaces = false,
}) => showServerWindow(
  context,
  _MakeServer(session),
  maxWidth: 960,
  maxHeight: 720,
  fits: true,
  replaces: replaces,
);

enum _Step {
  questions,
  look,

  /// Only on a phone. Elsewhere the roles stand beside the channels.
  roles,
  made,
}

class _MakeServer extends StatefulWidget {
  const _MakeServer(this.session);

  final Session session;

  @override
  State<_MakeServer> createState() => _MakeServerState();
}

class _MakeServerState extends State<_MakeServer> {
  final _name = TextEditingController();

  /// Kept for each, so that going back loses nothing.
  final _all = {for (final one in Pattern.values) one: ReadyChoices(one)};
  Pattern? _pattern;
  _Step _step = _Step.questions;
  bool _isBusy = false;
  String? _problem;

  /// Whether the last try may have worked, because no answer came.
  bool _isUnsure = false;
  bool _hasInvited = false;
  String? _serverId;

  /// The longest name that the server takes.
  static const _longestName = 60;

  ReadyChoices get _choices => _all[_pattern]!;
  String get _serverName => cleanLine(_name.text, _longestName);

  @override
  void dispose() {
    _name.dispose();
    for (final choices in _all.values) {
      choices.dispose();
    }
    super.dispose();
  }

  void _goTo(_Step step) => setState(() {
    _step = step;
    _problem = null;
    _isUnsure = false;
  });

  void _next() {
    final missing = _serverName.isEmpty
        ? 'Give the server a name.'
        : _pattern == null
        ? 'Choose what it is for.'
        : null;
    missing == null ? _goTo(_Step.look) : setState(() => _problem = missing);
  }

  Future<void> _make() async {
    final session = widget.session;
    setState(() {
      _isBusy = true;
      _isUnsure = false;
      _problem = null;
    });
    try {
      final made = await session.api.createServer(
        _serverName,
        moveIn: _choices.moveIn,
      );
      _serverId = made.id;
      _step = _Step.made;
      if (mounted) setState(() => _isBusy = false);
      // It tries again by itself until it is loaded.
      await session.openMade(made);
    } on ApiException catch (error) {
      if (_serverId != null) return;
      _isUnsure = switch (error.problem) {
        ApiProblem.offline || ApiProblem.notNull9 => true,
        _ => false,
      };
      _problem = _isUnsure
          ? 'The connection broke. Everything was made, or nothing. Look '
                'whether it is there before you try again.'
          : 'Nothing was made. ${problemText(session, error)}';
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _look() async {
    setState(() => _isBusy = true);
    try {
      await widget.session.findNewServer();
      if (mounted) Navigator.pop(context);
    } on ApiException catch (error) {
      _problem = error.message;
    }
    if (mounted) setState(() => _isBusy = false);
  }

  @override
  Widget build(BuildContext context) {
    final isPhone = MediaQuery.sizeOf(context).width < phoneWidth;
    // A window that gets wider shows them beside the channels.
    final step = _step == _Step.roles && !isPhone ? _Step.look : _step;
    return PopScope(
      canPop: !_isBusy && (step == _Step.questions || step == _Step.made),
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || _isBusy) return;
        _goTo(step == _Step.roles ? _Step.look : _Step.questions);
      },
      child: Material(
        type: MaterialType.transparency,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: switch (step) {
            _Step.questions => _questions(isPhone),
            _Step.made => ListenableBuilder(
              listenable: widget.session,
              builder: (_, _) => _made(),
            ),
            _ => ListenableBuilder(
              listenable: _choices,
              builder: (_, _) =>
                  step == _Step.roles ? _roles() : _preview(isPhone),
            ),
          },
        ),
      ),
    );
  }

  Widget _questions(bool isPhone) {
    final cards = [
      for (final one in Pattern.values)
        _PatternCard(
          one,
          isChosen: one == _pattern,
          onChosen: () => setState(() {
            _pattern = one;
            _problem = null;
          }),
        ),
    ];
    Widget pair(Widget first, Widget second) => IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Expanded(child: first),
          Expanded(child: second),
        ],
      ),
    );
    return ServerWindowPage(
      fits: true,
      title: 'Make a server',
      problem: _problem,
      body: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            LabelledField(
              label: 'Name of the server',
              controller: _name,
              longest: _longestName,
              onSubmitted: _next,
            ),
            const SectionTitle('What is it for?'),
            if (isPhone)
              ...cards
            else ...[
              pair(cards[0], cards[1]),
              pair(cards[2], cards[3]),
            ],
            const Muted(
              'You see everything before anything is made. All of it can be '
              'changed later.',
            ),
          ],
        ),
      ),
      buttons: [
        OutlinedButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _next, child: const Text('Next')),
      ],
    );
  }

  Widget _preview(bool isPhone) {
    final choices = _choices;
    final roles = choices.pattern.roles;
    final count = roles.where(choices.has).length;
    final channels = [
      for (final channel in choices.channels)
        _PartRow(
          key: ObjectKey(channel),
          choices: choices,
          part: channel,
          sign: Icon(switch (channel.kind) {
            ChannelKind.text => Icons.tag,
            ChannelKind.voice => Icons.volume_up_outlined,
          }, size: 20),
          notes: [?choices.seenBy(channel), ?channel.about],
        ),
      if (choices.hasNoChannel)
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Note(
            icon: Icons.info_outline,
            text:
                'Without any channel, you start with one for text and one for '
                'voice.',
          ),
        ),
    ];
    final rights = Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Muted(
        'Nobody gets full rights but you, the owner. ${choices.withoutRole}',
      ),
    );
    return ServerWindowPage(
      fits: true,
      title: _serverName,
      problem: _problem,
      body: SingleChildScrollView(
        key: const ValueKey('channels'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (isPhone || roles.isEmpty) ...[
              const SectionTitle('Channels'),
              ...channels,
              if (roles.isNotEmpty)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('Roles, $count'),
                  subtitle: roles.any((one) => choices.problemOf(one) != null)
                      ? const Problem('A name needs a look.')
                      : null,
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _isBusy ? null : () => _goTo(_Step.roles),
                ),
            ] else
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 28,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [const SectionTitle('Channels'), ...channels],
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [const SectionTitle('Roles'), ..._roleRows],
                    ),
                  ),
                ],
              ),
            rights,
          ],
        ),
      ),
      buttons: [
        OutlinedButton(
          onPressed: _isBusy ? null : () => _goTo(_Step.questions),
          child: const Text('Back'),
        ),
        if (_isUnsure) ...[
          OutlinedButton(
            onPressed: _isBusy || !choices.isReady ? null : _make,
            child: const Text('Try again'),
          ),
          FilledButton(
            onPressed: _isBusy ? null : _look,
            child: const Text('Look at the servers'),
          ),
        ] else
          FilledButton(
            onPressed: _isBusy || !choices.isReady ? null : _make,
            child: Text(isPhone ? 'Make it' : choices.button),
          ),
      ],
    );
  }

  List<Widget> get _roleRows => [
    for (final role in _choices.pattern.roles)
      _PartRow(
        key: ObjectKey(role),
        choices: _choices,
        part: role,
        sign: Icon(Icons.circle, size: 14, color: readColour(role.color)),
        text: _choices.says(role).can,
        notes: [_choices.says(role).cannot],
      ),
  ];

  Widget _roles() => ServerWindowPage(
    fits: true,
    title: 'Roles',
    body: SingleChildScrollView(
      key: const ValueKey('roles'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ..._roleRows,
          const SizedBox(height: 12),
          Muted(_choices.withoutRole),
        ],
      ),
    ),
    buttons: [
      FilledButton(
        onPressed: () => _goTo(_Step.look),
        child: const Text('Back to the channels'),
      ),
    ],
  );

  Widget _made() {
    final session = widget.session;
    final server = session.serverId == _serverId ? session.server : null;
    final first = _choices.forNewPeople;
    return ServerWindowPage(
      fits: true,
      title: '$_serverName is ready',
      body: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 16,
          children: [
            const Text('Invite the first people.'),
            if (server?.permissions.contains('create_invites') ?? false)
              InviteMaker(
                session: session,
                roleId: first == null
                    ? null
                    : server!.roles
                          .where((role) => !role.isEveryone)
                          .where((role) => role.name == first)
                          .firstOrNull
                          ?.id,
                onMade: () => setState(() => _hasInvited = true),
              ),
          ],
        ),
      ),
      buttons: [
        OutlinedButton(
          onPressed: () => Navigator.pop(context),
          child: Text(_hasInvited ? 'Done' : 'Later'),
        ),
      ],
    );
  }
}

/// One answer to what the server is for.
class _PatternCard extends StatelessWidget {
  const _PatternCard(
    this.pattern, {
    required this.isChosen,
    required this.onChosen,
  });

  final Pattern pattern;
  final bool isChosen;
  final VoidCallback onChosen;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return MergeSemantics(
      child: Semantics(
        inMutuallyExclusiveGroup: true,
        checked: isChosen,
        child: Material(
          type: MaterialType.transparency,
          shape: RoundedRectangleBorder(
            borderRadius: palette.corners,
            side: BorderSide(
              color: isChosen ? palette.accent : palette.muted,
              width: isChosen ? 2 : 1,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onChosen,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                spacing: 14,
                children: [
                  Icon(pattern.icon),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          pattern.title,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Muted(pattern.about),
                      ],
                    ),
                  ),
                  // Keeps its place, so that no text moves.
                  Visibility.maintain(
                    visible: isChosen,
                    child: const Icon(Icons.check),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A channel or role to tick and to rename.
class _PartRow extends StatefulWidget {
  const _PartRow({
    super.key,
    required this.choices,
    required this.part,
    required this.sign,
    required this.notes,
    this.text,
  });

  final ReadyChoices choices;
  final Object part;
  final Widget sign;
  final String? text;
  final List<String> notes;

  @override
  State<_PartRow> createState() => _PartRowState();
}

class _PartRowState extends State<_PartRow> {
  final _renameButton = FocusNode();

  /// Only while it is renamed.
  TextEditingController? _field;
  late String _before;

  ReadyChoices get _choices => widget.choices;
  String get _name => _choices.nameOf(widget.part);

  @override
  void dispose() {
    _renameButton.dispose();
    _field?.dispose();
    super.dispose();
  }

  void _start() => setState(() {
    _before = _name;
    _field = TextEditingController(text: _name)
      ..selection = TextSelection(baseOffset: 0, extentOffset: _name.length);
  });

  void _end({bool takesBack = false, bool returnsFocus = true}) {
    final field = _field;
    if (field == null) return;
    setState(() => _field = null);
    if (takesBack) _choices.rename(widget.part, _before);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      field.dispose();
      if (returnsFocus && mounted) _renameButton.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final isRole = widget.part is ReadyRole;
    final isOn = _choices.has(widget.part);
    final problem = _choices.problemOf(widget.part);
    void tick(bool? value) => _choices.set(widget.part, value ?? false);
    final about = [
      if (problem != null) Problem(problem),
      if (widget.text case final text?) Text(text),
      for (final note in widget.notes) Muted(note),
    ];
    final field = _field;
    final row = field == null
        ? Row(
            children: [
              Expanded(
                child: CheckboxListTile(
                  controlAffinity: ListTileControlAffinity.leading,
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: isOn,
                  onChanged: tick,
                  title: Row(
                    spacing: 10,
                    children: [
                      widget.sign,
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _name,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: isOn ? null : context.palette.muted,
                              ),
                            ),
                            ...about,
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              IconButton(
                focusNode: _renameButton,
                tooltip: 'Rename $_name',
                onPressed: _start,
                icon: const Icon(Icons.edit_outlined, size: 20),
              ),
            ],
          )
        : Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CallbackShortcuts(
                  bindings: {
                    const SingleActivator(LogicalKeyboardKey.escape): () =>
                        _end(takesBack: true),
                  },
                  child: Focus(
                    skipTraversal: true,
                    canRequestFocus: false,
                    onFocusChange: (hasFocus) {
                      if (!hasFocus) _end(returnsFocus: false);
                    },
                    child: LabelledField(
                      label: 'Name of the ${isRole ? 'role' : 'channel'}',
                      controller: field,
                      autofocus: true,
                      longest: isRole ? longestRoleName : longestChannelName,
                      onChanged: (name) => _choices.rename(widget.part, name),
                      onSubmitted: _end,
                    ),
                  ),
                ),
                ...about,
              ],
            ),
          );
    return CallbackShortcuts(
      bindings: {
        if (field == null) const SingleActivator(LogicalKeyboardKey.f2): _start,
      },
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: context.palette.line)),
        ),
        child: row,
      ),
    );
  }
}
