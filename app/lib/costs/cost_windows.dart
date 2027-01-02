import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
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
import 'write_cost.dart';

/// Shows the lists of shared costs of a channel, or one of them.
typedef ShowCosts = void Function(Channel channel, {String? listId});

/// Lets everything below it open shared costs.
class CostsScope extends InheritedWidget {
  const CostsScope({super.key, required this.show, required super.child});

  final ShowCosts show;

  static ShowCosts? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<CostsScope>()?.show;

  @override
  bool updateShouldNotify(CostsScope old) => false;
}

/// Whether this person may write something down in [channel]. What ends something, such as
/// paying back or leaving, needs no permission.
bool mayWriteCosts(Channel channel) => channel.may('send_messages');

/// Has the person write down a cost in [channel], and shows it in its list. Without a list,
/// they start one first.
Future<void> writeCostIn(
  BuildContext context,
  Session session,
  Channel channel,
) async {
  final show = CostsScope.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final List<CostTitle> lists;
  try {
    lists = await session.api.costs.lists(channel.id);
  } on ApiException catch (error) {
    messenger
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(costProblem(error))));
    return;
  }
  if (!context.mounted) return;
  final mine = [
    for (final list in lists)
      if (list.has(session.account.id)) list,
  ];
  final String? listId;
  if (mine.isNotEmpty) {
    listId = await writeCost(context, session, channel, mine);
  } else if (lists.isNotEmpty) {
    // Otherwise there would be two lists for the same evenings.
    listId = lists.first.id;
  } else {
    listId = await startCostList(context, session, channel);
  }
  if (listId != null) show?.call(channel, listId: listId);
}

/// Has the person say that they gave back what they owe someone.
Future<void> payBack(
  BuildContext context,
  Session session,
  CostList list,
  CostTransfer transfer,
) => showCallWindow<void>(
  context,
  _PayWindow(session: session, list: list, transfer: transfer),
  closesBeside: false,
);

/// Has the person say that a cost is not right.
Future<void> objectTo(
  BuildContext context,
  Session session,
  CostList list,
  CostEntry entry, {
  required bool mayWrite,
}) => showCallWindow<void>(
  context,
  _LineWindow(
    title: 'This is not right',
    label: 'Why? You can leave this empty',
    about:
        'Everyone on the list sees that you said so. The cost doesn\'t count '
        'until you take it back or someone changes it.',
    longest: longestObjection,
    // Words are only for people who may write in the channel.
    hasField: mayWrite,
    mayBeEmpty: true,
    button: 'Say so',
    onDone: (words) => session.api.costs.object(list.id, entry.id, words),
  ),
  closesBeside: false,
);

/// Has the person write another name for [list].
Future<void> renameCostList(
  BuildContext context,
  Session session,
  CostList list,
) => showCallWindow<void>(
  context,
  _LineWindow(
    title: 'Change the name',
    label: 'Name',
    text: list.name,
    longest: longestListName,
    button: 'Save',
    onDone: (name) => session.api.costs.rename(list.id, name),
  ),
  closesBeside: false,
);

/// Has the person ask more people to join [list].
Future<void> askForList(
  BuildContext context,
  Session session,
  Channel channel,
  CostList list,
) => showCallWindow<void>(
  context,
  _AskWindow(session: session, channel: channel, list: list),
  closesBeside: false,
);

/// Shows who is on a list, and what each of them gets or owes.
Future<void> showCostPeople(
  BuildContext context,
  Session session,
  String listId,
) => showCallWindow<void>(
  context,
  _PeopleWindow(session: session, listId: listId),
);

/// Asks before it does something that can't be undone. True once it is done.
Future<bool> confirmCost(
  BuildContext context, {
  required String title,
  required String text,
  required String button,
  required Future<void> Function() onYes,
}) async =>
    await showCallWindow<bool>(
      context,
      _ConfirmWindow(title: title, text: text, button: button, onYes: onYes),
    ) ??
    false;

class _PayWindow extends StatefulWidget {
  const _PayWindow({
    required this.session,
    required this.list,
    required this.transfer,
  });

  final Session session;
  final CostList list;

  /// What this person owes.
  final CostTransfer transfer;

  @override
  State<_PayWindow> createState() => _PayWindowState();
}

class _PayWindowState extends State<_PayWindow> with SendsCosts {
  late final _amount = TextEditingController(
    text: plainMoney(widget.transfer.amount, widget.list.currency),
  );
  int? _sent;
  String _nonce = randomId();

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  void _pay(int amount) {
    // As in the window for a cost.
    if (_sent != null && _sent != amount) _nonce = randomId();
    _sent = amount;
    final CostTransfer(:from, :to) = widget.transfer;
    unawaited(
      send(() async {
        await widget.session.api.costs.pay(
          widget.list.id,
          from: from,
          to: to,
          amount: amount,
          nonce: _nonce,
        );
        return null;
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final currency = widget.list.currency;
    final name = widget.list.person(widget.transfer.to)?.name ?? 'them';
    final amount = switch (readMoney(_amount.text, currency)) {
      final amount? when amount > 0 && amount <= mostMoney => amount,
      _ => null,
    };
    return CallWindow(
      title: 'I paid $name back',
      actions: [
        cancel,
        FilledButton(
          onPressed: isBusy || amount == null ? null : () => _pay(amount),
          child: Text(orAgain('Tell $name')),
        ),
      ],
      children: [
        Labelled(
          'How much',
          child: MoneyField(
            label: 'How much',
            controller: _amount,
            currency: currency,
            isEnabled: !isBusy,
            autofocus: true,
            onChanged: typed,
          ),
        ),
        if (_amount.text.trim().isNotEmpty && amount == null) NoMoney(currency),
        Text(
          'It can be a part of what you owe. It counts once $name says that it '
          'arrived. Null9 moves no money.',
          style: TextStyle(
            fontSize: 15,
            height: 1.4,
            color: context.palette.muted,
          ),
        ),
        ?notDone('Not saved'),
      ],
    );
  }
}

/// Asks for one line of text.
class _LineWindow extends StatefulWidget {
  const _LineWindow({
    required this.title,
    required this.label,
    required this.longest,
    required this.button,
    required this.onDone,
    this.text = '',
    this.about,
    this.hasField = true,
    this.mayBeEmpty = false,
  });

  final String title;
  final String label;
  final String text;
  final String? about;
  final int longest;
  final bool hasField;
  final bool mayBeEmpty;
  final String button;
  final Future<void> Function(String text) onDone;

  @override
  State<_LineWindow> createState() => _LineWindowState();
}

class _LineWindowState extends State<_LineWindow> with SendsCosts {
  late final _text = TextEditingController(text: widget.text);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  bool get _isReady =>
      !isBusy && (widget.mayBeEmpty || _text.text.trim().isNotEmpty);

  void _done() {
    if (!_isReady) return;
    unawaited(
      send(() async {
        await widget.onDone(_text.text.trim());
        return null;
      }),
    );
  }

  @override
  Widget build(BuildContext context) => CallWindow(
    title: widget.title,
    actions: [
      cancel,
      FilledButton(
        onPressed: _isReady ? _done : null,
        child: Text(orAgain(widget.button)),
      ),
    ],
    children: [
      if (widget.hasField)
        LabelledField(
          label: widget.label,
          controller: _text,
          autofocus: true,
          isEnabled: !isBusy,
          longest: widget.longest,
          onChanged: (_) => typed(),
          onSubmitted: _done,
        ),
      if (widget.about case final about?)
        Text(
          about,
          style: TextStyle(
            fontSize: 15,
            height: 1.4,
            color: context.palette.muted,
          ),
        ),
      ?notDone('Not saved'),
    ],
  );
}

class _AskWindow extends StatefulWidget {
  const _AskWindow({
    required this.session,
    required this.channel,
    required this.list,
  });

  final Session session;
  final Channel channel;
  final CostList list;

  @override
  State<_AskWindow> createState() => _AskWindowState();
}

class _AskWindowState extends State<_AskWindow> with SendsCosts {
  Set<String> _chosen = {};

  /// Those who were asked before something went wrong.
  final Set<String> _asked = {};

  void _ask() => unawaited(
    send(() async {
      for (final id in [..._chosen]) {
        try {
          await widget.session.api.costs.ask(widget.list.id, id);
        } on ApiException catch (error) {
          if (error.problem != ApiProblem.conflict) rethrow;
          throw ApiException(
            error.problem,
            '${widget.session.nameOf(id)}: ${error.message}',
          );
        }
        _asked.add(id);
        _chosen = {..._chosen}..remove(id);
      }
      return null;
    }),
  );

  @override
  Widget build(BuildContext context) => CallWindow(
    title: 'Ask someone else',
    actions: [
      cancel,
      FilledButton(
        onPressed: isBusy || _chosen.isEmpty ? null : _ask,
        child: Text(orAgain('Ask them')),
      ),
    ],
    children: [
      PeopleToAsk(
        session: widget.session,
        channel: widget.channel,
        leftOut: {
          for (final person in widget.list.people) person.id,
          ..._asked,
        },
        chosen: _chosen,
        onChosen: isBusy
            ? null
            : (ids) => setState(() {
                problem = null;
                _chosen = ids;
              }),
      ),
      const CostFact(
        Icons.group_outlined,
        'Whoever joins sees all costs of the list, also the earlier ones.',
      ),
      ?notDone('Not everyone was asked'),
    ],
  );
}

class _PeopleWindow extends StatefulWidget {
  const _PeopleWindow({required this.session, required this.listId});

  final Session session;
  final String listId;

  @override
  State<_PeopleWindow> createState() => _PeopleWindowState();
}

class _PeopleWindowState extends State<_PeopleWindow> {
  @override
  void initState() {
    super.initState();
    widget.session.costs.lists.show(widget.listId);
  }

  @override
  void dispose() {
    widget.session.costs.lists.hide(widget.listId);
    super.dispose();
  }

  String _about(CostList list, CostPerson person) {
    if (!person.hasJoined) return 'Was asked, and has not answered yet';
    final balance = person.balance;
    final isOwn = person.id == widget.session.account.id;
    final sum = money(balance, list.currency);
    return switch (balance) {
      0 => 'Even',
      > 0 => isOwn ? 'You get back $sum' : 'Gets back $sum',
      _ => isOwn ? 'You owe $sum' : 'Owes $sum',
    };
  }

  Future<void> _takeOff(CostList list, CostPerson person) => confirmCost(
    context,
    title: person.hasJoined
        ? 'Take ${person.name} off the list?'
        : 'Take back that you asked ${person.name}?',
    text: person.hasJoined
        ? 'Their name and their parts go from every cost, and what they paid '
              'goes too. What is open stays as one sum, without their name.'
        : 'They can\'t join any more, unless someone asks them again.',
    button: person.hasJoined ? 'Take them off' : 'Take it back',
    onYes: () => widget.session.api.costs.takeOff(list.id, person.id),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session.costs,
    builder: (context, _) {
      final list = widget.session.costs.lists[widget.listId]?.list;
      final ownId = widget.session.account.id;
      return CallWindow(
        title: 'Who is on it',
        close: 'Close',
        children: [
          if (list == null)
            Text(
              widget.session.costs.lists.isGone(widget.listId)
                  ? 'You are no longer on this list'
                  : 'Loading who is on the list…',
            )
          else
            Column(
              children: [
                for (final person in list.people)
                  ListTile(
                    key: ValueKey(person.id),
                    contentPadding: EdgeInsets.zero,
                    leading: PersonPicture(
                      id: person.id,
                      name: person.name,
                      size: 32,
                      takesFocus: false,
                    ),
                    title: Text(
                      person.id == ownId ? '${person.name}, you' : person.name,
                    ),
                    subtitle: Text(
                      [
                        _about(list, person),
                        if (person.id == list.runBy) 'runs the list',
                      ].join(', '),
                      style: TextStyle(
                        fontSize: 15,
                        color: context.palette.muted,
                      ),
                    ),
                    trailing: list.runBy != ownId || person.id == ownId
                        ? null
                        : IconButton(
                            tooltip: 'Take ${person.name} off the list',
                            icon: const Icon(Icons.close),
                            onPressed: () => unawaited(_takeOff(list, person)),
                          ),
                  ),
              ],
            ),
        ],
      );
    },
  );
}

class _ConfirmWindow extends StatefulWidget {
  const _ConfirmWindow({
    required this.title,
    required this.text,
    required this.button,
    required this.onYes,
  });

  final String title;
  final String text;
  final String button;
  final Future<void> Function() onYes;

  @override
  State<_ConfirmWindow> createState() => _ConfirmWindowState();
}

class _ConfirmWindowState extends State<_ConfirmWindow> with SendsCosts {
  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return CallWindow(
      title: widget.title,
      actions: [
        cancel,
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: palette.leave,
            foregroundColor: palette.onLeave,
          ),
          onPressed: isBusy
              ? null
              : () => unawaited(
                  send(() async {
                    await widget.onYes();
                    return true;
                  }),
                ),
          child: Text(orAgain(widget.button)),
        ),
      ],
      children: [
        Text(widget.text, style: const TextStyle(fontSize: 16, height: 1.4)),
        ?notDone('That did not work'),
      ],
    );
  }
}
