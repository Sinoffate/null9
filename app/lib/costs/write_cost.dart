import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../profiles/person_picture.dart';
import '../random_id.dart';
import '../screens/call_places.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'cost.dart';
import 'cost_words.dart';
import 'money.dart';
import 'cost_parts.dart';

/// Has the person start a list. Answers with its id, or null if they started none.
Future<String?> startCostList(
  BuildContext context,
  Session session,
  Channel channel,
) => showCallWindow<String>(
  context,
  _StartWindow(session: session, channel: channel),
  closesBeside: false,
);

/// Has the person write down a cost on one of [lists], at first on the one with the id
/// [listId]. With [entry], they change that one. Answers with the id of the list, or null if
/// nothing was written down.
Future<String?> writeCost(
  BuildContext context,
  Session session,
  Channel channel,
  List<CostTitle> lists, {
  String? listId,
  CostEntry? entry,
}) => showCallWindow<String>(
  context,
  _WriteWindow(
    session: session,
    lists: lists,
    listId: listId ?? lists.first.id,
    entry: entry,
  ),
  closesBeside: false,
);

class _StartWindow extends StatefulWidget {
  const _StartWindow({required this.session, required this.channel});

  final Session session;
  final Channel channel;

  @override
  State<_StartWindow> createState() => _StartWindowState();
}

class _StartWindowState extends State<_StartWindow> with SendsCosts {
  final _name = TextEditingController();
  late String _currency = currencyOf(
    View.of(context).platformDispatcher.locale.countryCode,
  );
  Set<String> _chosen = {};

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  bool get _isReady => !isBusy && _name.text.trim().isNotEmpty;

  void _start() {
    if (!_isReady) return;
    unawaited(
      send(
        () => widget.session.api.costs.start(
          widget.channel.id,
          name: _name.text.trim(),
          currency: _currency,
          people: [..._chosen],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => CallWindow(
    title: 'A list for shared costs',
    actions: [
      cancel,
      FilledButton(
        onPressed: _isReady ? _start : null,
        child: Text(orAgain(_chosen.isEmpty ? 'Start the list' : 'Ask them')),
      ),
    ],
    children: [
      SideBySide(
        LabelledField(
          label: 'Name',
          controller: _name,
          autofocus: true,
          isEnabled: !isBusy,
          longest: longestListName,
          onChanged: (_) => typed(),
          onSubmitted: _start,
        ),
        Labelled(
          'Currency',
          child: DropdownButtonFormField<String>(
            isExpanded: true,
            initialValue: _currency,
            menuMaxHeight: 400,
            selectedItemBuilder: (context) => [
              for (final one in currencies)
                Text(
                  one.sign.trim() == one.code
                      ? one.code
                      : '${one.code}, ${one.sign}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
            ],
            items: [
              for (final one in currencies)
                DropdownMenuItem(
                  value: one.code,
                  child: Text('${one.name}, ${one.sign.trim()}'),
                ),
            ],
            onChanged: isBusy ? null : (code) => _currency = code!,
          ),
        ),
      ),
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          const Text('Who is on it', style: TextStyle(fontSize: 15)),
          PeopleToAsk(
            session: widget.session,
            channel: widget.channel,
            leftOut: {widget.session.account.id},
            chosen: _chosen,
            onChosen: isBusy ? null : (ids) => setState(() => _chosen = ids),
          ),
        ],
      ),
      Column(
        spacing: 8,
        children: [
          const CostFact(
            Icons.group_outlined,
            'Each of them is asked, and joins with their own yes.',
          ),
          CostFact(
            Icons.visibility_off_outlined,
            'Only people on the list see that it exists. Nothing shows in '
            '${widget.channel.name}.',
          ),
          const CostFact(
            Icons.visibility_outlined,
            'Whoever runs this server can read it.',
          ),
          const CostFact(costIcon, 'Null9 only adds up. It never moves money.'),
        ],
      ),
      ?notDone('The list was not started'),
    ],
  );
}

class _WriteWindow extends StatefulWidget {
  const _WriteWindow({
    required this.session,
    required this.lists,
    required this.listId,
    required this.entry,
  });

  final Session session;

  /// Those that this person is on.
  final List<CostTitle> lists;
  final String listId;

  /// The one to change. Null for a new one.
  final CostEntry? entry;

  @override
  State<_WriteWindow> createState() => _WriteWindowState();
}

class _WriteWindowState extends State<_WriteWindow> with SendsCosts {
  late String _listId = widget.listId;
  late final _what = TextEditingController(text: widget.entry?.what);
  late final _amount = TextEditingController(
    text: switch (widget.entry) {
      final entry? => plainMoney(entry.amount, _currency),
      null => null,
    },
  );
  late String _paidBy = widget.entry?.paidBy ?? widget.session.account.id;
  late bool _isMonthly = widget.entry?.repeatsOn != null;

  /// Who has no part in it.
  late final Set<String> _without = switch ((widget.entry, _list)) {
    (final entry?, final list?) => {
      for (final person in list.joined)
        if (!entry.shares.containsKey(person.id)) person.id,
    },
    _ => {},
  };

  /// What was typed for each person, where the parts are not equal.
  final Map<String, TextEditingController> _parts = {};
  late bool _isEqual = widget.entry?.isEqual ?? true;

  /// What was sent last, and the number that keeps the server from writing it down twice.
  /// Something else gets another number, or the server would take it for the same.
  (String, CostDraft)? _sentTo;
  String _nonce = randomId();

  Session get _session => widget.session;
  CostList? get _list => _session.costs.lists[_listId]?.list;
  String get _currency =>
      widget.lists.firstWhere((list) => list.id == _listId).currency;
  String get _ownId => _session.account.id;

  @override
  void initState() {
    super.initState();
    _session.costs.lists.show(_listId);
    if (widget.entry case final entry? when !_isEqual) {
      for (final MapEntry(key: id, value: part) in entry.shares.entries) {
        _partOf(id).text = plainMoney(part, _currency);
      }
    }
  }

  @override
  void dispose() {
    _session.costs.lists.hide(_listId);
    _what.dispose();
    _amount.dispose();
    for (final part in _parts.values) {
      part.dispose();
    }
    super.dispose();
  }

  TextEditingController _partOf(String id) =>
      _parts.putIfAbsent(id, TextEditingController.new);

  void _choose(String listId) {
    if (listId == _listId) return;
    _session.costs.lists
      ..show(listId)
      ..hide(_listId);
    setState(() {
      _listId = listId;
      // The others are not the same people.
      _paidBy = _ownId;
      _without.clear();
      _isEqual = true;
      problem = null;
    });
  }

  int? get _sum => switch (readMoney(_amount.text, _currency)) {
    final sum? when sum > 0 && sum <= mostMoney => sum,
    _ => null,
  };

  List<String> _sharing(CostList list) => [
    for (final person in list.joined)
      if (!_without.contains(person.id)) person.id,
  ];

  /// What was typed for someone. An empty field is no part, and null is no amount.
  int? _typedPart(String id) => switch (_partOf(id).text.trim()) {
    '' => 0,
    final text => readMoney(text, _currency),
  };

  void _changeParts(CostList list) {
    final sharing = _sharing(list);
    setState(() {
      problem = null;
      _isEqual = !_isEqual;
      if (_isEqual) return;
      final equal = equalParts(_sum ?? 0, sharing, _paidBy);
      for (final person in list.joined) {
        final part = equal[person.id] ?? 0;
        _partOf(person.id).text = part == 0 ? '' : plainMoney(part, _currency);
      }
    });
  }

  /// Null while something is missing.
  CostDraft? _draft(CostList? list) {
    final sum = _sum;
    final what = _what.text.trim();
    if (list == null || sum == null || what.isEmpty) return null;
    final Map<String, int?> parts;
    if (_isEqual) {
      parts = {for (final id in _sharing(list)) id: null};
    } else {
      final typed = {
        for (final person in list.joined) person.id: _typedPart(person.id),
      };
      if (typed.containsValue(null)) return null;
      if (typed.values.fold(0, (all, part) => all + part!) != sum) return null;
      parts = typed..removeWhere((_, part) => part == 0);
    }
    if (parts.isEmpty || list.person(_paidBy) == null) return null;
    return CostDraft(
      what: what,
      amount: sum,
      paidBy: _paidBy,
      parts: parts,
      day: widget.entry?.day ?? DateTime.now(),
      isMonthly: _isMonthly,
    );
  }

  void _write(CostDraft draft) {
    final listId = _listId;
    final api = _session.api.costs;
    final entry = widget.entry;
    if (_sentTo case (final list, final old)
        when list != listId || '${old.toJson()}' != '${draft.toJson()}') {
      _nonce = randomId();
    }
    _sentTo = (listId, draft);
    unawaited(
      send(() async {
        await (entry == null
            ? api.write(listId, draft, nonce: _nonce)
            : api.change(listId, entry.id, draft, version: entry.version));
        return listId;
      }),
    );
  }

  Widget _people(CostList list) {
    final muted = TextStyle(fontSize: 15, color: context.palette.muted);
    final sum = _sum;
    final equal = equalParts(sum ?? 0, _sharing(list), _paidBy);
    final hasCents = sum != null && equal.values.toSet().length > 1;
    String nameOf(CostPerson person) =>
        person.id == _ownId ? 'You' : person.name;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const Text('Who shares it', style: TextStyle(fontSize: 15)),
            LinkButton(
              _isEqual ? 'Not in equal parts…' : 'In equal parts',
              onPressed: isBusy ? null : () => _changeParts(list),
            ),
          ],
        ),
        for (final person in list.joined)
          if (_isEqual)
            PersonBox(
              key: ValueKey(person.id),
              id: person.id,
              name: person.name,
              isOwn: person.id == _ownId,
              isOn: !_without.contains(person.id),
              end: sum == null || _without.contains(person.id)
                  ? null
                  : money(equal[person.id]!, _currency),
              onChanged: isBusy
                  ? null
                  : (isOn) => setState(() {
                      problem = null;
                      isOn
                          ? _without.remove(person.id)
                          : _without.add(person.id);
                    }),
            )
          else
            Padding(
              key: ValueKey(person.id),
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                spacing: 12,
                children: [
                  PersonPicture(
                    id: person.id,
                    name: person.name,
                    size: 26,
                    takesFocus: false,
                  ),
                  Expanded(
                    child: Text(
                      nameOf(person),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 16),
                    ),
                  ),
                  SizedBox(
                    width: 130,
                    child: MoneyField(
                      label: 'Part of ${nameOf(person)}',
                      controller: _partOf(person.id),
                      currency: _currency,
                      isEnabled: !isBusy,
                      onChanged: typed,
                    ),
                  ),
                ],
              ),
            ),
        const SizedBox(height: 8),
        if (!_isEqual)
          _Missing(
            sum: sum,
            parts: [for (final person in list.joined) _typedPart(person.id)],
            currency: _currency,
          )
        else if (equal.isEmpty)
          const Problem('Choose who shares it.')
        else if (hasCents)
          Text(
            equal.containsKey(_paidBy)
                ? 'What is left over goes to whoever paid.'
                : 'What is left over goes to the first ones.',
            style: muted,
          ),
        if (list.people.length > list.joined.length)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'Costs can be shared with '
              '${namesInWords([for (final person in list.people)
                if (!person.hasJoined) person.name])} '
              'once they said yes.',
              style: muted,
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session.costs,
    builder: (context, _) {
      final list = _list;
      final draft = _draft(list);
      final isNew = widget.entry == null;
      final typed = _amount.text.trim();
      return CallWindow(
        title: isNew ? 'Write down a cost' : 'Change the cost',
        actions: [
          cancel,
          FilledButton(
            onPressed: isBusy || draft == null ? null : () => _write(draft),
            child: Text(orAgain(isNew ? 'Write it down' : 'Save')),
          ),
        ],
        children: [
          if (isNew && widget.lists.length > 1)
            Labelled(
              'On the list',
              child: DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: _listId,
                items: [
                  for (final one in widget.lists)
                    DropdownMenuItem(
                      value: one.id,
                      child: Text(
                        listNameOf(context, one.name),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: isBusy ? null : (id) => _choose(id!),
              ),
            ),
          SideBySide(
            LabelledField(
              label: 'What',
              controller: _what,
              autofocus: true,
              isEnabled: !isBusy,
              longest: longestCost,
              onChanged: (_) => this.typed(),
            ),
            Labelled(
              'How much',
              child: MoneyField(
                label: 'How much',
                controller: _amount,
                currency: _currency,
                isEnabled: !isBusy,
                onChanged: this.typed,
              ),
            ),
          ),
          if (typed.isNotEmpty && _sum == null) NoMoney(_currency),
          if (list == null)
            switch (_session.costs.lists.problemOf(_listId)) {
              final problem? => Problem(costProblem(problem)),
              null => const Text('Loading who is on the list…'),
            }
          else ...[
            Labelled(
              'Who paid',
              child: DropdownButtonFormField<String>(
                key: ValueKey(_listId),
                isExpanded: true,
                initialValue: list.person(_paidBy) == null ? null : _paidBy,
                items: [
                  for (final person in list.joined)
                    DropdownMenuItem(
                      value: person.id,
                      child: Text(
                        person.id == _ownId ? 'You' : person.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: isBusy
                    ? null
                    : (id) => setState(() => _paidBy = id!),
              ),
            ),
            _people(list),
          ],
          MergeSemantics(
            child: Row(
              spacing: 12,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Every month',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        'For something like a rented server. Until you stop it.',
                        style: TextStyle(
                          fontSize: 15,
                          color: context.palette.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: _isMonthly,
                  onChanged: isBusy
                      ? null
                      : (isOn) => setState(() => _isMonthly = isOn),
                ),
              ],
            ),
          ),
          ?notDone(
            isNew
                ? 'The cost was not written down'
                : 'The cost was not changed',
          ),
        ],
      );
    },
  );
}

/// Says what the typed parts lack.
class _Missing extends StatelessWidget {
  const _Missing({
    required this.sum,
    required this.parts,
    required this.currency,
  });

  /// Null while there is no amount.
  final int? sum;

  /// Null for something that is no amount.
  final List<int?> parts;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final sum = this.sum;
    if (parts.contains(null)) return NoMoney(currency);
    if (sum == null) return const SizedBox.shrink();
    final missing = sum - parts.fold<int>(0, (all, part) => all + part!);
    if (missing == 0) return const SizedBox.shrink();
    final all = money(sum, currency);
    return Semantics(
      liveRegion: true,
      child: Row(
        spacing: 8,
        children: [
          const Icon(Icons.info_outline, size: 18),
          Expanded(
            child: Text(
              missing > 0
                  ? '${money(missing, currency)} of $all is still missing.'
                  : 'The parts are ${money(missing, currency)} more than $all.',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }
}
