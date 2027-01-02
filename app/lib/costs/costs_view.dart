import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../profiles/person_picture.dart';
import '../screens/menu_parts.dart';
import '../screens/message_tile.dart' show timeOf;
import '../screens/parts.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'cost.dart';
import 'cost_parts.dart';
import 'cost_windows.dart';
import 'cost_words.dart';
import 'costs.dart';
import 'money.dart';
import 'write_cost.dart';

/// The lists of shared costs of a channel that this person is on or was asked to join, one
/// at a time.
class CostsView extends StatefulWidget {
  const CostsView({
    super.key,
    required this.session,
    required this.channel,
    required this.listId,
    required this.onList,
  });

  final Session session;
  final Channel channel;

  /// The list that was chosen. Null for the first one.
  final String? listId;
  final ValueChanged<String?> onList;

  @override
  State<CostsView> createState() => _CostsViewState();
}

class _CostsViewState extends State<CostsView> with WidgetsBindingObserver {
  /// The list on screen, which stays loaded.
  String? _shown;
  bool _isBusy = false;

  /// Whether the payments are on screen instead of the costs.
  bool _showsPayments = false;

  /// Lists that this person left here, so that nobody has to tell them.
  final Set<String> _left = {};

  /// Whether the list on screen is gone because someone else did that.
  bool _wasTakenOff = false;

  Session get _session => widget.session;
  Costs get _costs => _session.costs;
  String get _ownId => _session.account.id;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _costs
      ..titles.show(widget.channel.id)
      ..listed = widget.channel.id
      ..addListener(_follow);
    _follow();
  }

  @override
  void didUpdateWidget(CostsView old) {
    super.didUpdateWidget(old);
    if (widget.listId != old.listId) {
      _wasTakenOff = false;
      _showsPayments = false;
      _follow();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _costs
      ..removeListener(_follow)
      ..titles.hide(widget.channel.id);
    if (_costs.listed == widget.channel.id) _costs.listed = null;
    if (_shown case final id?) _costs.lists.hide(id);
    super.dispose();
  }

  List<CostTitle>? get _titles => _costs.titles[widget.channel.id];

  /// The one to show: what was chosen, else what waits for an answer, else the first.
  CostTitle? get _title {
    final titles = _titles ?? const [];
    return titles
            .where((one) => one.id == (widget.listId ?? _shown))
            .firstOrNull ??
        titles.where((one) => !one.has(_ownId)).firstOrNull ??
        titles.firstOrNull;
  }

  /// Keeps the list on screen loaded, and no other one.
  void _follow() {
    final titles = _titles;
    final old = _shown;
    if (titles != null &&
        old != null &&
        !titles.any((one) => one.id == old) &&
        !_left.contains(old)) {
      _wasTakenOff = true;
    }
    final title = _title;
    final now = title != null && title.has(_ownId) ? title.id : null;
    if (now != old && titles != null) {
      _shown = now;
      if (now != null) _costs.lists.show(now);
      if (old != null) _costs.lists.hide(old);
    }
    if (mounted) setState(() {});
  }

  /// Does something at once, and says so if it did not work out.
  Future<void> _do(Future<void> Function() send, {String? done}) async {
    if (_isBusy) return;
    final messenger = ScaffoldMessenger.of(context);
    void say(String text) => messenger
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(text)));
    setState(() => _isBusy = true);
    try {
      await send();
      if (done != null) say(done);
    } on ApiException catch (error) {
      say(
        error.problem == ApiProblem.offline
            ? 'Not saved. Check your connection and try again.'
            : costProblem(error),
      );
    }
    _reload();
    if (mounted) setState(() => _isBusy = false);
  }

  /// The server tells of each change too, but that can take longer.
  void _reload([void _]) {
    if (_shown case final id?) return _costs.changed(widget.channel.id, id);
    _costs.titles.changed(widget.channel.id);
  }

  void _pick(String? id) {
    setState(() => _wasTakenOff = false);
    widget.onList(id);
  }

  Future<void> _start() async {
    final id = await startCostList(context, _session, widget.channel);
    if (id == null || !mounted) return;
    _costs.titles.changed(widget.channel.id);
    _pick(id);
  }

  Future<void> _write({CostEntry? entry}) async {
    final id = await writeCost(
      context,
      _session,
      widget.channel,
      [
        for (final list in _titles!)
          if (list.has(_ownId)) list,
      ],
      listId: _shown,
      entry: entry,
    );
    if (id == null || !mounted) return;
    _costs.changed(widget.channel.id, id);
    if (id != _shown) _pick(id);
  }

  Future<void> _leave(CostList list) async {
    final me = list.person(_ownId);
    final sum = (me?.balance ?? 0) + (me?.fromPeopleWhoLeft ?? 0);
    final names = [
      for (final transfer in list.transfers)
        if (transfer.from == _ownId)
          '${list.person(transfer.to)?.name} '
              '${money(transfer.amount, list.currency)}',
    ];
    _left.add(list.id);
    final isLast = list.joined.length == 1;
    final hasLeft = await confirmCost(
      context,
      title: 'Leave "${listNameOf(context, list.name)}"?',
      text: [
        if (names.isNotEmpty)
          'You still owe ${namesInWords(names)}.'
        else if (sum > 0)
          'You would still get back ${money(sum, list.currency)}.',
        if (isLast)
          'Nobody else is on it, so the list goes for good.'
        else
          'Your name and your parts go from every entry, and what you paid '
              'goes too. The others keep one sum, without your name. You '
              'can\'t see the list after that.',
      ].join(' '),
      button: 'Leave the list',
      onYes: () => _session.api.costs.takeOff(list.id, _ownId),
    );
    _afterLeaving(list.id, isGone: hasLeft);
  }

  Future<void> _delete(CostList list) async {
    _left.add(list.id);
    final isGone = await confirmCost(
      context,
      title: 'Delete "${listNameOf(context, list.name)}"?',
      text:
          'It goes for everyone on it, with every cost and what is still '
          'open. Nobody can bring it back.',
      button: 'Delete the list',
      onYes: () => _session.api.costs.delete(list.id),
    );
    _afterLeaving(list.id, isGone: isGone);
  }

  void _afterLeaving(String id, {required bool isGone}) {
    if (!isGone) {
      _left.remove(id);
      return;
    }
    if (!mounted) return;
    _costs.changed(widget.channel.id, id);
    _pick(null);
  }

  bool get _isConnected => _session.liveStatus.value.isConnected;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session.liveStatus,
    builder: (context, _) {
      final titles = _titles;
      if (titles == null) {
        final problem = _costs.titles.problemOf(widget.channel.id);
        return problem == null
            ? const Center(child: Text('Loading shared costs…'))
            : _Empty(
                icon: Icons.warning_amber_rounded,
                title: 'The costs could not be loaded',
                text: costProblem(problem),
                action: OutlinedButton(
                  onPressed: () => _costs.titles.retry(widget.channel.id),
                  child: const Text('Try again'),
                ),
              );
      }
      final title = _title;
      final inset = context.palette.threadInset;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_wasTakenOff)
            Padding(
              padding: EdgeInsets.fromLTRB(inset, 10, inset, 0),
              child: Semantics(
                liveRegion: true,
                child: const _Box(
                  child: Row(
                    spacing: 12,
                    children: [
                      Icon(Icons.info_outline, size: 20),
                      Expanded(
                        child: Text(
                          'You are no longer on this list',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          Expanded(
            child: title == null
                ? (_wasTakenOff ? const SizedBox() : _nothing(context))
                : title.has(_ownId)
                ? _listOf(context, title, titles)
                : _asked(context, title, titles),
          ),
        ],
      );
    },
  );

  Widget _nothing(BuildContext context) => _Empty(
    icon: costIcon,
    title: 'You are on no list here',
    text: 'Write down who paid for what, and see who owes whom.',
    action: mayWriteCosts(widget.channel)
        ? OutlinedButton(
            onPressed: _isConnected ? () => unawaited(_start()) : null,
            child: const Text('Start a list'),
          )
        : null,
  );

  /// The name of the list, with a menu to go to another one.
  Widget _names(
    BuildContext context,
    String name,
    String id,
    List<CostTitle> titles,
  ) => MenuAnchor(
    crossAxisUnconstrained: false,
    style: const MenuStyle(maximumSize: WidgetStatePropertyAll(Size(320, 340))),
    menuChildren: menuGroups([
      [
        for (final one in titles)
          MenuRow(
            icon: one.id == id ? Icons.check : costIcon,
            text: [
              listNameOf(context, one.name),
              if (!one.has(_ownId)) 'you were asked',
            ].join(', '),
            onPressed: () => _pick(one.id),
          ),
      ],
      [
        if (mayWriteCosts(widget.channel))
          MenuRow(
            icon: Icons.add,
            text: 'Start another list…',
            onPressed: _isConnected ? () => unawaited(_start()) : null,
          ),
      ],
    ]),
    builder: (context, menu, _) => TextButton(
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        minimumSize: const Size(48, 44),
      ),
      onPressed: () => menu.isOpen ? menu.close() : menu.open(),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          Flexible(
            child: Text(
              listNameOf(context, name),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 17),
            ),
          ),
          const Icon(Icons.expand_more, size: 20),
        ],
      ),
    ),
  );

  Widget _asked(BuildContext context, CostTitle title, List<CostTitle> titles) {
    final people = title.people.values.toList();
    final isReady = _isConnected && !_isBusy;
    return ListView(
      padding: _inset(context),
      children: [
        if (titles.length > 1)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: _names(context, title.name, title.id, titles),
          ),
        _Box(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              Semantics(
                header: true,
                child: Text(
                  listNameOf(context, title.name),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              Text(
                '${title.askedByName ?? 'Someone'} asks you to join this list '
                'of shared costs, in ${currencyInWords(title.currency)}. '
                '${namesInWords(people)} ${people.length == 1 ? 'is' : 'are'} '
                'on it.',
                style: TextStyle(height: 1.35, color: context.palette.muted),
              ),
              const CostFact(
                costIcon,
                'Costs that people share with you show here, and who owes '
                'whom. Null9 never moves money.',
              ),
              const CostFact(
                Icons.visibility_outlined,
                'The people on the list can read it, and so can whoever runs '
                'this server.',
              ),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  FilledButton(
                    onPressed: isReady
                        ? () => unawaited(
                            _do(() async {
                              await _session.api.costs.join(title.id);
                              if (mounted) _pick(title.id);
                            }),
                          )
                        : null,
                    child: const Text('Join the list'),
                  ),
                  OutlinedButton(
                    onPressed: isReady
                        ? () => unawaited(
                            _do(
                              () =>
                                  _session.api.costs.takeOff(title.id, _ownId),
                            ),
                          )
                        : null,
                    child: const Text('No, thanks'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _listMenu(CostList list) {
    final mayWrite = mayWriteCosts(widget.channel);
    return menuGroups([
      [
        if (mayWrite)
          MenuRow(
            icon: Icons.person_add_outlined,
            text: 'Ask someone else…',
            onPressed: () => unawaited(
              askForList(context, _session, widget.channel, list).then(_reload),
            ),
          ),
        MenuRow(
          icon: Icons.group_outlined,
          text: 'Who is on it',
          onPressed: () =>
              unawaited(showCostPeople(context, _session, list.id)),
        ),
        if (mayWrite)
          MenuRow(
            icon: Icons.edit_outlined,
            text: 'Change the name…',
            onPressed: () => unawaited(
              renameCostList(context, _session, list).then(_reload),
            ),
          ),
      ],
      [
        MenuRow(
          icon: Icons.logout,
          text: 'Leave the list…',
          onPressed: () => unawaited(_leave(list)),
        ),
        if (list.runBy == _ownId)
          MenuRow(
            icon: Icons.delete_outline,
            text: 'Delete the list…',
            onPressed: () => unawaited(_delete(list)),
          ),
      ],
    ]);
  }

  Widget _listOf(
    BuildContext context,
    CostTitle title,
    List<CostTitle> titles,
  ) {
    final palette = context.palette;
    final page = _costs.lists[title.id];
    if (page == null) {
      return switch (_costs.lists.problemOf(title.id)) {
        null => const Center(child: Text('Loading shared costs…')),
        final problem => _Empty(
          icon: Icons.warning_amber_rounded,
          title: 'The costs could not be loaded',
          text: costProblem(problem),
          action: OutlinedButton(
            onPressed: () => _costs.lists.retry(title.id),
            child: const Text('Try again'),
          ),
        ),
      };
    }
    final list = page.list;
    final isReady = _isConnected && !_isBusy;
    if (_showsPayments) {
      return _Payments(
        key: ValueKey(page),
        session: _session,
        list: list,
        onBack: () => setState(() => _showsPayments = false),
        onRemove: !isReady
            ? null
            : (payment) => unawaited(
                _do(
                  () => _session.api.costs.removePayment(list.id, payment.id),
                ),
              ),
      );
    }
    final asked = [
      for (final person in list.people)
        if (!person.hasJoined) person.name,
    ];
    final joined = list.joined.length;
    final seen = CostFact(
      Icons.visibility_outlined,
      '${joined == 1 ? 'Only you see this list.' : 'Only the $joined of you see this list.'} '
      'Whoever runs this server can read it too.',
    );
    // A small screen needs its room for the costs.
    final isSmall =
        MediaQuery.sizeOf(context).width < phoneWidth || hasLargeText(context);
    final canWrite = mayWriteCosts(widget.channel);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            padding: _inset(context),
            children: [
              Row(
                spacing: 8,
                children: [
                  Expanded(
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: _names(context, list.name, list.id, titles),
                    ),
                  ),
                  _Faces([
                    for (final person in list.people)
                      (
                        id: person.id,
                        name: person.name,
                        isFaint: !person.hasJoined,
                      ),
                  ], size: 22),
                  _Menu(
                    tooltip: 'Options of this list',
                    isEnabled: isReady,
                    children: _listMenu(list),
                  ),
                ],
              ),
              if (!_isConnected)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Semantics(
                    liveRegion: true,
                    child: Row(
                      spacing: 8,
                      children: [
                        const Icon(Icons.warning_amber_rounded, size: 18),
                        Expanded(
                          child: Text(
                            'Not connected. This is from '
                            '${timeOf(context, page.at)}.',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (asked.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: CostFact(
                    Icons.schedule,
                    'Waiting for a yes from ${namesInWords(asked)}',
                  ),
                ),
              for (final payment in list.waiting)
                if (payment.to == _ownId)
                  _Arrived(
                    key: ValueKey(payment.id),
                    name: list.person(payment.from)?.name ?? 'Someone',
                    sum: money(payment.amount, list.currency),
                    onYes: !isReady
                        ? null
                        : () => unawaited(
                            _do(
                              () => _session.api.costs.receive(
                                list.id,
                                payment.id,
                              ),
                            ),
                          ),
                    onNo: !isReady
                        ? null
                        : () => unawaited(
                            _do(
                              () => _session.api.costs.removePayment(
                                list.id,
                                payment.id,
                              ),
                              done:
                                  '${list.person(payment.from)?.name} can say '
                                  'so again once it is there.',
                            ),
                          ),
                  ),
              if (page.entries.isEmpty && page.list.transfers.isEmpty) ...[
                if (_sum(list) != 0) _sums(list, isReady: isReady),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    'Nothing is written down yet.',
                    style: TextStyle(color: palette.muted),
                  ),
                ),
              ] else
                _sums(list, isReady: isReady),
              for (final entry in page.entries)
                _EntryBox(
                  key: ValueKey(entry.id),
                  list: list,
                  entry: entry,
                  ownId: _ownId,
                  menu: _entryMenu(list, entry),
                  isReady: isReady,
                  onAgree: () => unawaited(
                    _do(() => _session.api.costs.agree(list.id, entry.id)),
                  ),
                ),
              if (page.hasMore)
                TextButton(
                  onPressed: () => _costs.more(list.id),
                  child: const Text('Show earlier costs'),
                ),
              if (page.hasPayments) ...[
                const Divider(height: 24),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                  shape: RoundedRectangleBorder(borderRadius: palette.corners),
                  leading: const Icon(Icons.check, size: 20),
                  title: const Text('Paid back'),
                  trailing: const Icon(Icons.chevron_right, size: 20),
                  onTap: () => setState(() => _showsPayments = true),
                ),
              ],
              if (isSmall)
                Padding(padding: const EdgeInsets.only(top: 12), child: seen),
            ],
          ),
        ),
        if (canWrite || !isSmall)
          Container(
            decoration: BoxDecoration(
              border: isSmall
                  ? Border(top: BorderSide(color: palette.line))
                  : null,
            ),
            padding: EdgeInsets.fromLTRB(
              palette.threadInset,
              10,
              palette.threadInset,
              14,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                if (!isSmall) seen,
                if (canWrite)
                  OutlinedButton.icon(
                    icon: const Icon(Icons.add, size: 20),
                    label: const Text('Write down a cost'),
                    onPressed: isReady ? () => unawaited(_write()) : null,
                  ),
              ],
            ),
          ),
      ],
    );
  }

  /// What this person gets back in the end, or owes if it is below 0.
  int _sum(CostList list) => switch (list.person(_ownId)) {
    final me? => me.balance + me.fromPeopleWhoLeft,
    null => 0,
  };

  Widget _sums(CostList list, {required bool isReady}) {
    final palette = context.palette;
    final currency = list.currency;
    final sum = _sum(list);
    final fromLeft = list.person(_ownId)?.fromPeopleWhoLeft ?? 0;
    final mine = [
      for (final transfer in list.transfers)
        if (transfer.from == _ownId || transfer.to == _ownId) transfer,
    ];
    // What this person said that they paid, and nobody confirmed yet.
    final said = [
      for (final payment in list.waiting)
        if (payment.from == _ownId) payment,
    ];
    if (mine.isEmpty && said.isEmpty && fromLeft == 0) {
      return _Box(
        child: Row(
          spacing: 10,
          children: [
            const Icon(Icons.check_circle_outline, size: 20),
            Text(list.transfers.isEmpty ? 'All even' : 'You are even'),
          ],
        ),
      );
    }
    Widget row(Widget picture, String text, {int? amount, Widget? button}) =>
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          // What is at the end goes below the text where there is no room beside it.
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            runSpacing: 6,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 10,
                children: [
                  picture,
                  Flexible(child: Text(text)),
                ],
              ),
              if (amount != null)
                Text(
                  money(amount, currency),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ?button,
            ],
          ),
        );
    Widget face(String id) => PersonPicture(
      id: id,
      name: list.person(id)?.name ?? '',
      size: 24,
      takesFocus: false,
    );
    int waitingFor(String id) => said
        .where((payment) => payment.to == id)
        .fold(0, (all, payment) => all + payment.amount);
    final owed = [
      for (final transfer in mine)
        if (transfer.from == _ownId) transfer,
    ];
    return _Box(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MergeSemantics(
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 10,
              children: [
                Text(switch (sum) {
                  0 => 'Together it is even',
                  > 0 => 'You get back',
                  _ => 'You owe',
                }),
                if (sum != 0)
                  Text(
                    money(sum, currency),
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
              ],
            ),
          ),
          const Divider(height: 18),
          for (final transfer in mine)
            if (transfer.to == _ownId)
              row(
                face(transfer.from),
                '${list.person(transfer.from)?.name} owes you',
                amount: transfer.amount,
              ),
          for (final transfer in owed)
            if (transfer.amount > waitingFor(transfer.to))
              row(
                face(transfer.to),
                // The sum is above if there is only one.
                [
                  'To ${list.person(transfer.to)?.name}',
                  if (owed.length > 1 || -sum != transfer.amount)
                    money(transfer.amount, currency),
                ].join(', '),
                button: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 40),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                  ),
                  onPressed: !isReady
                      ? null
                      : () => unawaited(
                          payBack(
                            context,
                            _session,
                            list,
                            CostTransfer(
                              from: transfer.from,
                              to: transfer.to,
                              amount: transfer.amount - waitingFor(transfer.to),
                            ),
                          ).then(_reload),
                        ),
                  child: const Text('I paid it back…'),
                ),
              ),
          for (final payment in said) ...[
            CostFact(
              Icons.schedule,
              'You said that you paid ${list.person(payment.to)?.name} '
              '${money(payment.amount, currency)}. Waiting for '
              '${list.person(payment.to)?.name}.',
            ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: LinkButton(
                'Take it back',
                onPressed: !isReady
                    ? null
                    : () => unawaited(
                        _do(
                          () => _session.api.costs.removePayment(
                            list.id,
                            payment.id,
                          ),
                        ),
                      ),
              ),
            ),
          ],
          if (fromLeft != 0) ...[
            row(
              Icon(Icons.group_outlined, size: 24, color: palette.muted),
              fromLeft > 0 ? 'People who left' : 'You owe people who left',
              amount: fromLeft,
            ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Padding(
                padding: const EdgeInsetsDirectional.only(start: 34),
                child: LinkButton(
                  'Let it go…',
                  onPressed: !isReady
                      ? null
                      : () => unawaited(_letGo(list, fromLeft)),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _letGo(CostList list, int amount) async {
    final sum = money(amount, list.currency);
    await confirmCost(
      context,
      title: 'Let it go?',
      text: amount > 0
          ? 'You would no longer get back $sum from people who left the list. '
                'Nobody else\'s sum changes.'
          : 'You would no longer owe $sum to people who left the list. Nobody '
                'else\'s sum changes.',
      button: 'Let it go',
      onYes: () => _session.api.costs.letGo(list.id),
    );
    if (mounted) _reload();
  }

  List<Widget> _entryMenu(CostList list, CostEntry entry) {
    final mayWrite = mayWriteCosts(widget.channel);
    final isMine = entry.isOf(_ownId);
    return menuGroups([
      [
        if (entry.concerns(_ownId) && !entry.objections.containsKey(_ownId))
          MenuRow(
            icon: Icons.help_outline,
            text: 'This is not right…',
            onPressed: () => unawaited(
              objectTo(
                context,
                _session,
                list,
                entry,
                mayWrite: mayWrite,
              ).then(_reload),
            ),
          ),
      ],
      if (isMine)
        [
          if (mayWrite) ...[
            MenuRow(
              icon: Icons.edit_outlined,
              text: 'Change it…',
              onPressed: () => unawaited(_write(entry: entry)),
            ),
            if (entry.repeatsOn != null)
              MenuRow(
                icon: Icons.repeat,
                text: 'Stop repeating',
                onPressed: () => unawaited(
                  _do(
                    () => _session.api.costs.change(
                      list.id,
                      entry.id,
                      entry.draft(isMonthly: false),
                      version: entry.version,
                    ),
                  ),
                ),
              ),
          ],
          MenuRow(
            icon: Icons.delete_outline,
            text: 'Delete it…',
            onPressed: () => unawaited(
              confirmCost(
                context,
                title: 'Delete "${whatOf(context, entry)}"?',
                text:
                    'It goes for everyone on the list, and who owes whom '
                    'changes.',
                button: 'Delete',
                onYes: () => _session.api.costs.remove(list.id, entry.id),
              ).then(_reload),
            ),
          ),
        ],
    ]);
  }
}

EdgeInsets _inset(BuildContext context) => EdgeInsets.fromLTRB(
  context.palette.threadInset,
  10,
  context.palette.threadInset,
  16,
);

/// Something on its own ground.
class _Box extends StatelessWidget {
  const _Box({super.key, required this.child, this.isFramed = false});

  final Widget child;

  /// Whether it waits for an answer.
  final bool isFramed;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 10),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: context.palette.panel,
      border: isFramed
          ? Border.all(color: context.palette.warning, width: 2)
          : null,
      borderRadius: context.palette.corners,
    ),
    child: child,
  );
}

class _Empty extends StatelessWidget {
  const _Empty({
    required this.icon,
    required this.title,
    required this.text,
    this.action,
  });

  final IconData icon;
  final String title;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          Icon(icon, size: 28),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 15, color: context.palette.muted),
          ),
          ?action,
        ],
      ),
    ),
  );
}

typedef _Face = ({String id, String name, bool isFaint});

/// The pictures of a few people in a row. A screen reader gets their names.
class _Faces extends StatelessWidget {
  const _Faces(this.people, {this.size = 20});

  final List<_Face> people;
  final double size;

  static const _most = 5;

  @override
  Widget build(BuildContext context) {
    final shown = people.length > _most
        ? people.take(_most - 1).toList()
        : people;
    final more = people.length - shown.length;
    return Semantics(
      label: namesInWords([for (final person in people) person.name]),
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 3,
        children: [
          for (final person in shown)
            Opacity(
              opacity: person.isFaint ? 0.5 : 1,
              child: PersonPicture(
                id: person.id,
                name: person.name,
                size: size,
                takesFocus: false,
              ),
            ),
          if (more > 0)
            Text(
              '+$more',
              style: TextStyle(fontSize: 14, color: context.palette.muted),
            ),
        ],
      ),
    );
  }
}

/// The three dots that open a menu. Nothing if there is nothing to choose.
class _Menu extends StatelessWidget {
  const _Menu({
    required this.tooltip,
    required this.isEnabled,
    required this.children,
  });

  final String tooltip;
  final bool isEnabled;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => children.isEmpty
      ? const SizedBox.shrink()
      : MenuAnchor(
          menuChildren: children,
          builder: (context, menu, _) => IconButton(
            tooltip: tooltip,
            icon: const Icon(Icons.more_horiz),
            onPressed: !isEnabled
                ? null
                : () => menu.isOpen ? menu.close() : menu.open(),
          ),
        );
}

/// Asks whether money arrived that someone says they paid.
class _Arrived extends StatelessWidget {
  const _Arrived({
    super.key,
    required this.name,
    required this.sum,
    required this.onYes,
    required this.onNo,
  });

  final String name;
  final String sum;

  /// Both are null while nothing can be sent.
  final VoidCallback? onYes;
  final VoidCallback? onNo;

  @override
  Widget build(BuildContext context) => _Box(
    isFramed: true,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '$name says they paid you $sum',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        Text(
          'It counts once you say so.',
          style: TextStyle(fontSize: 15, color: context.palette.muted),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            FilledButton.icon(
              icon: const Icon(Icons.check, size: 18),
              label: const Text('I got it'),
              onPressed: onYes,
            ),
            OutlinedButton(onPressed: onNo, child: const Text('Not yet')),
          ],
        ),
      ],
    ),
  );
}

/// One cost. A press shows the part of each person.
class _EntryBox extends StatefulWidget {
  const _EntryBox({
    super.key,
    required this.list,
    required this.entry,
    required this.ownId,
    required this.menu,
    required this.isReady,
    required this.onAgree,
  });

  final CostList list;
  final CostEntry entry;
  final String ownId;
  final List<Widget> menu;
  final bool isReady;

  /// Takes back that this person said that it is not right.
  final VoidCallback onAgree;

  @override
  State<_EntryBox> createState() => _EntryBoxState();
}

class _EntryBoxState extends State<_EntryBox> {
  bool _isOpen = false;

  String _name(String id) =>
      id == widget.ownId ? 'You' : widget.list.person(id)?.name ?? 'Someone';

  /// What the people say who think that it is not right.
  Iterable<String> _objections(BuildContext context) sync* {
    final objections = widget.entry.objections;
    for (final MapEntry(key: id, value: words) in objections.entries) {
      final name = _name(id);
      final said =
          '$name ${id == widget.ownId ? 'said' : 'says'} this is not right';
      yield words.isEmpty
          ? '$said.'
          : '$said: ${StreamerScope.safeText(context, words)}';
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final CostEntry(:amount, :counts, :day, :repeatsOn, :shares) = widget.entry;
    final currency = widget.list.currency;
    final now = DateTime.now();
    final small = TextStyle(fontSize: 15, color: palette.muted);
    final warning = TextStyle(fontSize: 15, color: palette.warning);
    return _Box(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  button: true,
                  expanded: _isOpen,
                  onTapHint: _isOpen ? 'hide the parts' : 'show the parts',
                  child: InkWell(
                    borderRadius: palette.corners,
                    onTap: () => setState(() => _isOpen = !_isOpen),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        spacing: 10,
                        children: [
                          Expanded(
                            child: Text(
                              whatOf(context, widget.entry),
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          Text(
                            money(amount, currency),
                            semanticsLabel: counts
                                ? null
                                : '${money(amount, currency)}, does not count',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: counts ? null : palette.muted,
                              decoration: counts
                                  ? null
                                  : TextDecoration.lineThrough,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              _Menu(
                tooltip: 'Options of this cost',
                isEnabled: widget.isReady,
                children: widget.menu,
              ),
            ],
          ),
          Row(
            spacing: 10,
            children: [
              Expanded(
                child: Text(
                  [
                    '${_name(widget.entry.paidBy)} paid',
                    dayOfCost(day, now),
                    if (widget.entry.wasChanged) 'changed',
                  ].join(', '),
                  style: small,
                ),
              ),
              _Faces([
                for (final id in shares.keys)
                  (
                    id: id,
                    name: widget.list.person(id)?.name ?? '',
                    isFaint: false,
                  ),
              ]),
            ],
          ),
          if (_isOpen)
            for (final MapEntry(key: id, value: part) in shares.entries)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        id == widget.ownId
                            ? 'Your part'
                            : 'Part of ${_name(id)}',
                        style: small,
                      ),
                    ),
                    Text(money(part, currency), style: small),
                  ],
                ),
              ),
          if (repeatsOn != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                spacing: 8,
                children: [
                  Icon(Icons.repeat, size: 16, color: palette.muted),
                  Expanded(
                    child: Text(
                      'Every month. The next one is on '
                      '${dayInWords(repeatsOn, withYear: repeatsOn.year != now.year)}',
                      style: small,
                    ),
                  ),
                ],
              ),
            ),
          if (!counts)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [
                  Icon(Icons.help_outline, size: 16, color: palette.warning),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final line in _objections(context))
                          Text(line, style: warning),
                        Text('It doesn\'t count for now.', style: warning),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          if (widget.entry.objections.containsKey(widget.ownId))
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: LinkButton(
                'It is right now',
                onPressed: widget.isReady ? widget.onAgree : null,
              ),
            ),
        ],
      ),
    );
  }
}

/// What was paid back, the newest first.
class _Payments extends StatefulWidget {
  const _Payments({
    super.key,
    required this.session,
    required this.list,
    required this.onBack,
    required this.onRemove,
  });

  final Session session;
  final CostList list;
  final VoidCallback onBack;

  /// Null while nothing can be sent.
  final ValueChanged<CostPayment>? onRemove;

  @override
  State<_Payments> createState() => _PaymentsState();
}

class _PaymentsState extends State<_Payments> {
  final List<CostPayment> _all = [];
  bool _hasMore = true;
  bool _isLoading = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (_isLoading) return;
    _isLoading = true;
    _problem = null;
    try {
      final (:payments, :hasMore) = await widget.session.api.costs.payments(
        widget.list.id,
        before: _all.lastOrNull?.id,
      );
      _all.addAll(payments);
      _hasMore = hasMore;
    } on ApiException catch (error) {
      _problem = costProblem(error);
    }
    _isLoading = false;
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final ownId = widget.session.account.id;
    final now = DateTime.now();
    String name(String id) => widget.list.person(id)?.name ?? 'Someone';
    return ListView(
      padding: _inset(context),
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'Back to the costs',
              icon: const Icon(Icons.chevron_left),
              onPressed: widget.onBack,
            ),
            Semantics(
              header: true,
              child: const Text(
                'Paid back',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        for (final payment in _all)
          _Box(
            key: ValueKey(payment.id),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${payment.from == ownId ? 'You' : name(payment.from)} '
                        'paid ${payment.to == ownId ? 'you' : name(payment.to)}',
                      ),
                      Text(
                        [
                          dayInWords(
                            payment.day,
                            withYear: payment.day.year != now.year,
                          ),
                          if (!payment.isReceived) 'not confirmed yet',
                        ].join(', '),
                        style: TextStyle(
                          fontSize: 15,
                          color: context.palette.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  money(payment.amount, widget.list.currency),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                if (payment.to == ownId ||
                    (payment.from == ownId && !payment.isReceived))
                  _Menu(
                    tooltip: 'Options of this payment',
                    isEnabled: widget.onRemove != null,
                    children: [
                      MenuRow(
                        icon: Icons.undo,
                        text: payment.to == ownId
                            ? 'It did not arrive'
                            : 'Take it back',
                        onPressed: () => widget.onRemove!(payment),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        if (_problem case final problem?) Problem(problem),
        if (_hasMore)
          TextButton(
            onPressed: _isLoading ? null : () => unawaited(_load()),
            child: Text(
              _problem != null
                  ? 'Try again'
                  : _all.isEmpty
                  ? 'Loading…'
                  : 'Show earlier ones',
            ),
          ),
      ],
    );
  }
}
