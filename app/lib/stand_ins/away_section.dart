import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../certificates/card_order.dart';
import '../permissions/navigation.dart';
import '../permissions/parts.dart' show Muted, SectionTitle;
import '../profiles/person_picture.dart';
import '../screens/parts.dart';
import '../screens/pick_member.dart';
import '../state/session.dart';
import '../two_factor/models.dart';
import '../two_factor/two_factor_dialogs.dart';
import 'models.dart';
import 'stand_in_parts.dart';
import 'stand_in_words.dart';

/// Whether the owner of the server on screen sees [AwaySection]. Who has a stand-in, or took
/// the server over, sees it without the switch too.
bool showsAwaySection(Session session) {
  final server = session.server;
  return server != null &&
      server.hasStandIns &&
      server.ownerId == session.account.id &&
      (session.triesLater ||
          session.standIns.on(server.id) != null ||
          session.standIns.wayBackOn(server.id) != null);
}

/// Who gets the server on screen if its owner is away for a long time.
class AwaySection extends StatefulWidget {
  const AwaySection({super.key, required this.session, this.isWanted = false});

  final Session session;

  /// Whether someone came here to see this.
  final bool isWanted;

  @override
  State<AwaySection> createState() => _AwaySectionState();
}

class _AwaySectionState extends State<AwaySection> {
  /// The name of whoever was the stand-in until now.
  String? _ended;
  bool _isBusy = false;
  String? _problem;

  Session get _session => widget.session;

  @override
  void initState() {
    super.initState();
    if (widget.isWanted) _show();
  }

  @override
  void didUpdateWidget(AwaySection old) {
    super.didUpdateWidget(old);
    if (widget.isWanted && !old.isWanted) _show();
  }

  void _show() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) unawaited(Scrollable.ensureVisible(context));
  });

  Future<void> _end(StandIn one) async {
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      await _session.api.standIns.end(one.serverId);
      _ended = one.phase == StandInPhase.asked ? null : one.person.displayName;
      await _session.standIns.load();
    } on ApiException catch (error) {
      _problem = explainStandIn(error);
    }
    if (mounted) setState(() => _isBusy = false);
  }

  void _pick() => ServerNavigation.of(context)(const StandInPlace());

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session.standIns,
    builder: (context, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        const SectionTitle('If you are away'),
        ..._content(),
        if (_problem case final problem?) Problem(problem),
      ],
    ),
  );

  List<Widget> _content() {
    final standIns = _session.standIns;
    final serverId = _session.serverId!;
    final way = standIns.wayBackOn(serverId);
    if (way != null && way.newOwner.id == _session.account.id) {
      final old = way.oldOwner.displayName;
      return [
        Text(
          'You took over from $old. $old can take the server back for '
          '${daysText(way.daysLeft)} more. Until then you can\'t remove $old, '
          'delete the server, give it to anyone else or pick a stand-in.',
          style: const TextStyle(fontSize: 16, height: 1.5),
        ),
        _buttons([
          OutlinedButton.icon(
            onPressed: () => unawaited(giveBack(context, _session, way)),
            icon: const Icon(Icons.undo),
            label: Text('Give it back to $old…'),
          ),
        ]),
      ];
    }
    final one = standIns.on(serverId);
    if (one == null) {
      if (!standIns.isKnown) {
        return [
          if (standIns.hasFailed) ...[
            const Fact(
              Icons.warning_amber_rounded,
              'This could not be loaded',
              detail: 'Check your connection.',
            ),
            _buttons([
              OutlinedButton(
                onPressed: standIns.load,
                child: const Text('Try again'),
              ),
            ]),
          ] else
            const Muted('Loading…'),
        ];
      }
      return [
        if (_ended case final name?)
          Facts([
            Fact(
              Icons.check_circle_outline,
              '$name is no longer your stand-in',
              detail: '$name can see that too.',
            ),
          ])
        else
          const Muted(
            "Pick someone who can take over this server if you don't use Null9 "
            'for a long time.',
          ),
        if (_session.triesLater)
          _buttons([
            OutlinedButton.icon(
              onPressed: _pick,
              icon: const Icon(Icons.person_add_alt),
              label: const Text('Pick a stand-in…'),
            ),
          ]),
      ];
    }
    final isAsked = one.phase == StandInPhase.asked;
    return [
      PersonLine(one.person, detail: _stateOf(one)),
      if (!isAsked) const _DaysCounted(),
      _buttons([
        if (!isAsked && _session.triesLater)
          OutlinedButton(
            onPressed: _isBusy ? null : _pick,
            child: const Text('Pick someone else…'),
          ),
        OutlinedButton(
          onPressed: _isBusy ? null : () => unawaited(_end(one)),
          child: Text(isAsked ? 'Take the question back' : 'End it'),
        ),
      ]),
    ];
  }

  static String _stateOf(StandIn one) => switch (one.phase) {
    StandInPhase.asked => switch (one.daysLeft) {
      final left? =>
        'Asked ${switch (14 - left) {
          <= 0 => 'today',
          1 => 'a day ago',
          final days => '$days days ago',
        }}. Can answer for ${daysText(left)}',
      null => 'Asked. Has not answered yet',
    },
    StandInPhase.waiting =>
      'Stand-in. Can step in after ${daysText(one.days ?? 60)} without you',
    StandInPhase.stepping =>
      'Gets this server ${inDays(one.daysLeft ?? 1)}. Press any key or click '
          'to stop it',
  };

  static Widget _buttons(List<Widget> children) =>
      Wrap(spacing: 10, runSpacing: 10, children: children);
}

class _DaysCounted extends StatelessWidget {
  const _DaysCounted();

  @override
  Widget build(BuildContext context) => const Fact(
    Icons.schedule,
    'Only days on which this server runs are counted. If it is off at night, '
    'it takes longer.',
  );
}

/// Hands a server to its old owner, as the new one.
Future<void> giveBack(
  BuildContext context,
  Session session,
  WayBack way,
) async {
  final old = way.oldOwner;
  final status = await _secondStepOf(context, session);
  if (status == null || !context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (context) => PasswordAndProof(
      session: session,
      status: status,
      title: 'Give ${way.serverName} back to ${old.displayName}?',
      text:
          '${old.displayName} (${old.username}) then owns the server again. You '
          'stay a member, with the roles that you have.',
      action: 'Give it back',
      purpose: CardPurpose.giveServer,
      onAction: (password, proof) async {
        await session.handOver(way.serverId, old.id, password, proof: proof);
        await session.standIns.load();
        if (context.mounted) Navigator.pop(context);
      },
    ),
  );
}

/// How this person proves who they are. Null if the server did not say, which it shows.
Future<TwoFactorStatus?> _secondStepOf(
  BuildContext context,
  Session session,
) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    return await session.api.twoFactor();
  } on ApiException catch (error) {
    messenger.showSnackBar(SnackBar(content: Text(error.message)));
    return null;
  }
}

/// Where the owner picks a stand-in, and reads what that means first.
class StandInPicker extends StatefulWidget {
  const StandInPicker({super.key, required this.session});

  final Session session;

  @override
  State<StandInPicker> createState() => _StandInPickerState();
}

class _StandInPickerState extends State<StandInPicker> {
  Member? _picked;
  int _days = 60;
  List<SignedInDevice> _silent = const [];

  Session get _session => widget.session;

  @override
  void initState() {
    super.initState();
    unawaited(_loadDevices());
  }

  Future<void> _loadDevices() async {
    final List<SignedInDevice> all;
    try {
      all = await _session.api.standIns.devices();
    } on ApiException {
      // It is advice. The server refuses what it has to.
      return;
    }
    if (!mounted) return;
    setState(
      () => _silent = [
        for (final device in all)
          // This one says it with the press that brought the person here.
          if (!device.saysHere && !device.isThis) device,
      ],
    );
  }

  Future<void> _choose() async {
    final server = _session.server!;
    final picked = await showDialog<Member>(
      context: context,
      builder: (_) => PickMemberDialog(
        session: _session,
        server: server,
        title: 'Who can take over ${server.name}?',
        text: 'They are asked first, and can say no.',
        whenAlone:
            'Nobody to pick yet. A stand-in has to be a member with an account '
            "here. Guests can't be one.",
        action: 'Choose',
      ),
    );
    if (picked != null && mounted) setState(() => _picked = picked);
  }

  Future<void> _ask(Member person) async {
    final serverId = _session.serverId!;
    var status = await _secondStepOf(context, _session);
    if (status == null || !mounted) return;
    final open = ServerNavigation.of(context);
    var isAsked = false;
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => PasswordAndProof(
          session: _session,
          status: status!,
          title: 'Is it you?',
          text: 'Null9 asks before someone else can get your server.',
          action: 'Ask ${person.displayName}',
          purpose: CardPurpose.pickStandIn,
          actsOnEnter: false,
          explain: (error) => switch (error.problem) {
            ApiProblem.appTooOld => explainStandIn(error),
            ApiProblem.wayBack =>
              "You can't pick a stand-in yet, because the old owner can still "
                  'take the server back.',
            _ => explainCode(error),
          },
          below: [
            if (!status!.isOn) ...[
              const Fact(
                Icons.shield_outlined,
                'Someone who learns your password could pick a stand-in too. A '
                'second step stops that.',
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () async {
                    await showDialog<void>(
                      context: context,
                      builder: (_) =>
                          TurnOnTwoFactor(session: _session, status: status!),
                    );
                    if (!context.mounted) return;
                    final now = await _secondStepOf(context, _session);
                    if (now != null && context.mounted) {
                      setState(() => status = now);
                    }
                  },
                  child: const Text('Turn on a second step'),
                ),
              ),
            ],
          ],
          onAction: (password, proof) async {
            final api = _session.api.standIns;
            Future<void> ask() => api.ask(
              serverId,
              person.id,
              password,
              days: _days,
              proof: proof,
            );
            try {
              await ask();
            } on ApiException catch (error) {
              if (error.problem != ApiProblem.appTooOld) rethrow;
              // A press of the button led here, so someone is there.
              await api.sayHere();
              await ask();
            }
            isAsked = true;
            await _session.standIns.load();
            if (context.mounted) Navigator.pop(context);
          },
        ),
      ),
    );
    if (isAsked && mounted) open(const OverviewPlace(showsAway: true));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_session, _session.standIns]),
    builder: (context, _) => ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 760),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: _content(context),
      ),
    ),
  );

  List<Widget> _content(BuildContext context) {
    final server = _session.server!;
    final way = _session.standIns.wayBackOn(server.id);
    if (way != null) {
      return [
        Facts([
          Fact(
            Icons.info_outline,
            "You can't pick a stand-in yet",
            detail:
                '${way.oldOwner.displayName} can still take this server back, '
                'for ${daysText(way.daysLeft)} more.',
          ),
        ]),
      ];
    }
    final picked = _picked;
    final name = picked?.displayName;
    final old = _session.standIns.on(server.id)?.person;
    return [
      Muted(
        "If you don't use Null9 for a long time, this person can take over "
        '${server.name}. Using it once, on any device, is enough to stop that.',
        size: 16,
      ),
      const Text('Who', style: TextStyle(fontSize: 15)),
      OutlinedButton(
        onPressed: _choose,
        child: Row(
          spacing: 10,
          children: [
            if (picked != null)
              PersonPicture(id: picked.id, name: picked.displayName, size: 30),
            Expanded(
              child: Text(
                picked == null
                    ? 'Choose a member'
                    : '${picked.displayName} (${picked.username})',
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const Icon(Icons.expand_more),
          ],
        ),
      ),
      const Text(
        'How long you have to be away first',
        style: TextStyle(fontSize: 15),
      ),
      RadioGroup<int>(
        groupValue: _days,
        onChanged: (days) => setState(() => _days = days ?? _days),
        child: Column(
          children: [
            for (final days in const [30, 60, 90])
              RadioListTile<int>(
                contentPadding: EdgeInsets.zero,
                value: days,
                title: Text('$days days'),
              ),
          ],
        ),
      ),
      const _DaysCounted(),
      Facts([
        Fact(
          Icons.tag,
          'also the hidden ones and what was written there before',
          strong: '${name ?? 'They'} will be able to read every channel,',
        ),
        const Fact(
          Icons.lock_outline,
          'Never your private messages, your password or your account',
        ),
        const Fact(
          Icons.undo,
          'You can take the server back for 30 days afterwards',
        ),
      ]),
      if (_silent.isNotEmpty)
        Facts([
          for (final device in _silent)
            Fact(
              Icons.warning_amber_rounded,
              '',
              strong: "${device.name} can't tell yet that you are there",
              detail:
                  'Update Null9 on it, or open it once. Messages and calls '
                  'from it count all the same.',
            ),
        ]),
      if (old != null && picked != null && old.id != picked.id)
        Fact(
          Icons.info_outline,
          '${old.displayName} stops being the stand-in when you ask',
        ),
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          FilledButton(
            onPressed: picked == null ? null : () => unawaited(_ask(picked)),
            child: Text(name == null ? 'Ask…' : 'Ask $name…'),
          ),
          OutlinedButton(
            onPressed: () => ServerNavigation.of(context)(
              const OverviewPlace(showsAway: true),
            ),
            child: const Text('Cancel'),
          ),
        ],
      ),
    ];
  }
}
