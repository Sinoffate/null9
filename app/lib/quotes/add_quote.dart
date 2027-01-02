import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../profiles/person_picture.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'models.dart';
import 'quote_actions.dart';
import 'quote_book.dart';

/// Lets someone type what a member of the server on screen said. Closing the window keeps
/// what they typed, and "Cancel" throws it away.
Future<void> showAddQuote(BuildContext context, Session session) =>
    showDialog<void>(
      context: context,
      builder: (_) => _AddQuote(
        session: session,
        serverId: session.serverId!,
        messenger: ScaffoldMessenger.of(context),
      ),
    );

class _AddQuote extends StatefulWidget {
  const _AddQuote({
    required this.session,
    required this.serverId,
    required this.messenger,
  });

  final Session session;
  final String serverId;
  final ScaffoldMessengerState messenger;

  @override
  State<_AddQuote> createState() => _AddQuoteState();
}

class _AddQuoteState extends State<_AddQuote> {
  late final QuoteDraft _draft = _session.quoteBook.draftFor(widget.serverId);
  late final _body = TextEditingController(text: _draft.body);
  late final _name = TextEditingController(
    text: switch (_picked) {
      final member? => _nameOf(member),
      null => '',
    },
  );
  final _nameFocus = FocusNode();
  bool _isBusy = false;
  String? _problem;

  Session get _session => widget.session;

  @override
  void dispose() {
    _body.dispose();
    _name.dispose();
    _nameFocus.dispose();
    super.dispose();
  }

  bool _isMe(Member member) => member.id == _session.account.id;

  String _nameOf(Member member) =>
      _isMe(member) ? '${member.displayName} (you)' : member.displayName;

  /// Those who can be quoted.
  List<Member> get _people => [
    for (final member in _session.members)
      if (member.isQuotable || _isMe(member)) member,
  ];

  Member? get _picked =>
      _people.where((one) => one.id == _draft.userId).firstOrNull;

  Iterable<Member> _matching(String typed) {
    final words = typed.trim().toLowerCase();
    // Someone who has picked one sees all of them, to change that.
    if (_picked case final member? when _nameOf(member) == typed) {
      return _people;
    }
    return _people.where(
      (one) =>
          _nameOf(one).toLowerCase().contains(words) ||
          one.username.toLowerCase().contains(words),
    );
  }

  Future<void> _pickDay() async {
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      initialDate: _draft.day ?? now,
      firstDate: DateTime(1970),
      lastDate: now,
    );
    if (day == null || !mounted) return;
    setState(() => _draft.day = DateUtils.isSameDay(day, now) ? null : day);
  }

  Future<void> _send(Member member) async {
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      final typed = await _session.api.typeQuote(
        widget.serverId,
        userId: member.id,
        body: _body.text,
        // The middle of the day, so that it stays that day a few time zones away.
        saidAt: switch (_draft.day) {
          final day? => DateTime(day.year, day.month, day.day, 12),
          null => null,
        },
      );
      _session.quoteBook
        ..dropDraft(widget.serverId)
        ..miss(widget.serverId);
      sayTyped(
        widget.messenger,
        _session,
        widget.serverId,
        typed,
        name: member.displayName,
      );
      if (mounted) Navigator.pop(context);
      return;
    } on ApiException catch (error) {
      _problem =
          'Not added. '
          '${error.message.replaceFirst('this person', member.displayName)}';
    }
    if (mounted) setState(() => _isBusy = false);
  }

  Widget _labelled(String label, Widget child) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 6,
    children: [
      ExcludeSemantics(
        child: Text(label, style: const TextStyle(fontSize: 15)),
      ),
      child,
    ],
  );

  Widget _who() => _labelled(
    'Who said it',
    RawAutocomplete<Member>(
      textEditingController: _name,
      focusNode: _nameFocus,
      displayStringForOption: _nameOf,
      optionsBuilder: (value) => _matching(value.text),
      onSelected: (member) => setState(() => _draft.userId = member.id),
      fieldViewBuilder: (context, controller, focus, onSubmitted) => Semantics(
        label: 'Who said it',
        child: TextField(
          controller: controller,
          focusNode: focus,
          enabled: !_isBusy,
          autocorrect: false,
          onTap: () => controller.selection = TextSelection(
            baseOffset: 0,
            extentOffset: controller.text.length,
          ),
          onChanged: (_) => setState(() => _draft.userId = null),
          onSubmitted: (_) => onSubmitted(),
          decoration: const InputDecoration(
            hintText: 'Name',
            suffixIcon: Icon(Icons.expand_more),
          ),
        ),
      ),
      optionsViewBuilder: (context, onSelected, options) => Align(
        alignment: AlignmentDirectional.topStart,
        child: Material(
          elevation: 6,
          color: context.palette.panel,
          borderRadius: context.palette.corners,
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 240),
            child: ListView.builder(
              padding: EdgeInsets.zero,
              shrinkWrap: true,
              itemCount: options.length,
              itemBuilder: (context, index) {
                final member = options.elementAt(index);
                final isAt = AutocompleteHighlightedOption.of(context) == index;
                return ListTile(
                  selected: isAt,
                  selectedTileColor: context.palette.selection,
                  leading: PersonPicture(
                    id: member.id,
                    name: member.displayName,
                    size: 24,
                    opensProfile: false,
                  ),
                  title: Text(_nameOf(member)),
                  onTap: () => onSelected(member),
                );
              },
            ),
          ),
        ),
      ),
    ),
  );

  Widget _when() {
    final day = _draft.day;
    final words = day == null
        ? 'Today'
        : MaterialLocalizations.of(context).formatMediumDate(day);
    return _labelled(
      'When',
      Semantics(
        label: 'When, $words',
        button: true,
        excludeSemantics: true,
        onTap: _isBusy ? null : () => unawaited(_pickDay()),
        child: InkWell(
          onTap: _isBusy ? null : () => unawaited(_pickDay()),
          borderRadius: context.palette.corners,
          child: InputDecorator(
            decoration: const InputDecoration(
              suffixIcon: Icon(Icons.calendar_today_outlined, size: 20),
            ),
            child: Text(words, style: Theme.of(context).textTheme.bodyLarge),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session,
    builder: (context, _) {
      final palette = context.palette;
      final member = _picked;
      final server = _session.nameOfServer(widget.serverId) ?? 'this server';
      final length = _body.text.trim().runes.length;
      final typed = _name.text.trim();
      final isNobody =
          member == null && typed.isNotEmpty && _matching(typed).isEmpty;
      final who = _who(), when = _when();
      final isNarrow =
          MediaQuery.sizeOf(context).width <
          MediaQuery.textScalerOf(context).scale(560);
      return AlertDialog(
        scrollable: true,
        title: Row(
          children: [
            Expanded(child: Text('Add a quote', style: windowTitle(context))),
            IconButton(
              tooltip: 'Close',
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.close),
            ),
          ],
        ),
        content: SizedBox(
          width: 470,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [
              LabelledField(
                label: 'What was said',
                controller: _body,
                lines: 3,
                autofocus: true,
                isEnabled: !_isBusy,
                help: length > maxQuoteLength
                    ? '$length of $maxQuoteLength characters. Make it shorter.'
                    : null,
                onChanged: (text) => setState(() => _draft.body = text),
              ),
              if (isNarrow) ...[
                who,
                when,
              ] else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 12,
                  children: [
                    Expanded(child: who),
                    Expanded(child: when),
                  ],
                ),
              if (isNobody)
                Note(
                  icon: Icons.info_outline,
                  text:
                      'Nobody here is called $typed, or they don\'t want to be '
                      'quoted. Only members can be quoted, because they are '
                      'asked first.',
                )
              else
                Text(
                  member == null
                      ? 'If someone else said it, they are asked first.'
                      : _isMe(member)
                      ? 'Every member of $server can read it.'
                      : '${member.displayName} is asked first. If they say '
                            'yes, every member of $server can read it.',
                  style: TextStyle(fontSize: 15, color: palette.muted),
                ),
              if (_problem case final problem?) Problem(problem),
            ],
          ),
        ),
        actions: [
          OutlinedButton(
            onPressed: () {
              _session.quoteBook.dropDraft(widget.serverId);
              Navigator.pop(context);
            },
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed:
                _isBusy ||
                    member == null ||
                    length == 0 ||
                    length > maxQuoteLength
                ? null
                : () => unawaited(_send(member)),
            child: Text(_problem == null ? 'Add it' : 'Try again'),
          ),
        ],
      );
    },
  );
}
