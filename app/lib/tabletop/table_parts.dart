import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../permissions/ranks.dart';
import '../profiles/person_picture.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'call_table.dart';
import 'dice.dart';
import 'roll_card.dart';
import 'turns.dart';

const diceIcon = Icons.casino_outlined;

/// Does something at the table, or shows why it did not work out.
Future<void> tryAtTable(
  BuildContext context,
  Future<void> Function() action,
) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await action();
  } on ApiException catch (error) {
    messenger.showSnackBar(SnackBar(content: Text(error.message)));
  }
}

/// A roll in the call, with who made it.
class PersonRoll extends StatelessWidget {
  const PersonRoll({
    super.key,
    required this.session,
    required this.table,
    required this.roll,
  });

  final Session session;
  final CallTable table;
  final DiceRoll roll;

  @override
  Widget build(BuildContext context) {
    final name = table.nameOf(roll.userId);
    return RollCard(
      roll: roll,
      name: name,
      nameColour: context.palette.roleOnMain(
        session.colourRoleOf(roll.userId)?.color,
      ),
      picture: PersonPicture(id: roll.userId, name: name, size: 20),
    );
  }
}

/// Whose turn it is and who comes then, above the people of a call. Opens the panel.
class TurnSign extends StatelessWidget {
  const TurnSign({super.key, required this.table, this.onOpen});

  final CallTable table;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: table,
    builder: (context, _) {
      final now = table.turns.current;
      if (!table.isOn || now == null) return const SizedBox.shrink();
      final palette = context.palette;
      final isMine = table.isMyTurn;
      final text = isMine ? palette.onAccent : palette.text;
      return Material(
        color: isMine ? palette.accent : palette.panel,
        borderRadius: palette.corners,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 9,
              children: [
                Icon(diceIcon, size: 18, color: text),
                Flexible(
                  child: Wrap(
                    spacing: 8,
                    children: [
                      Text(
                        isMine
                            ? 'Your turn'
                            : "${nameOfTurn(table, now)}'s turn",
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                          color: text,
                        ),
                      ),
                      if (thenWho(table) case final then?)
                        Text(
                          then,
                          style: TextStyle(
                            fontSize: 15,
                            color: isMine ? text : palette.muted,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// The name that someone has now, or that was typed for a monster.
String nameOfTurn(CallTable table, Turn turn) => switch (turn.userId) {
  final id? when table.people.containsKey(id) => table.nameOf(id),
  _ => turn.name,
};

/// Such as "then Orrin". Null if nobody else is on the list.
String? thenWho(CallTable table) => switch (table.turns.next) {
  final next? when table.isMe(next.userId) => 'then you',
  final next? => 'then ${nameOfTurn(table, next)}',
  null => null,
};

/// Says in the panel of the call that it is this person's turn, whatever page is open.
class MyTurnPanel extends StatelessWidget {
  const MyTurnPanel({super.key, required this.table});

  final CallTable table;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
        decoration: BoxDecoration(
          color: palette.selection,
          borderRadius: palette.corners,
        ),
        child: Row(
          spacing: 8,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'It is your turn',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: palette.listText,
                    ),
                  ),
                  if (thenWho(table) case final then?)
                    Text(
                      then,
                      style: TextStyle(fontSize: 13, color: palette.listMuted),
                    ),
                ],
              ),
            ),
            FilledButton.icon(
              onPressed: table.isConnected
                  ? () => unawaited(tryAtTable(context, table.next))
                  : null,
              icon: const Icon(Icons.check, size: 18),
              label: const Text('Done'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Lets rolls fall over the page of the call, for someone who has the panel closed.
class FallenDice extends StatefulWidget {
  const FallenDice({
    super.key,
    required this.session,
    required this.table,
    required this.shows,
    required this.child,
  });

  final Session session;
  final CallTable table;

  /// Whether that roll may fall here now.
  final bool Function(DiceRoll roll) shows;
  final Widget child;

  static const stays = Duration(seconds: 6);
  static const falls = Duration(seconds: 1);
  static const most = 3;

  @override
  State<FallenDice> createState() => _FallenDiceState();
}

class _FallenDiceState extends State<FallenDice> {
  late StreamSubscription<DiceRoll> _listening;
  final _shown = <DiceRoll>[];
  final _ends = <Timer>[];

  @override
  void initState() {
    super.initState();
    _listening = widget.table.fell.listen(_show);
  }

  void _show(DiceRoll roll) {
    if (!widget.shows(roll)) return;
    setState(() {
      _shown.add(roll);
      if (_shown.length > FallenDice.most) _shown.removeAt(0);
    });
    _ends.removeWhere((one) => !one.isActive);
    _ends.add(
      Timer(FallenDice.falls + FallenDice.stays, () {
        if (mounted) setState(() => _shown.remove(roll));
      }),
    );
  }

  @override
  void dispose() {
    unawaited(_listening.cancel());
    for (final end in _ends) {
      end.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      widget.child,
      if (_shown.where(widget.shows).toList() case final shown
          when shown.isNotEmpty)
        Positioned(
          right: 16,
          // Above the buttons at the bottom of the page.
          bottom: 72,
          width: 260,
          child: IgnorePointer(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                for (final roll in shown)
                  _Falling(
                    key: ValueKey(roll.id),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: context.palette.main,
                        borderRadius: context.palette.corners,
                        boxShadow: const [
                          BoxShadow(color: Color(0x66000000), blurRadius: 12),
                        ],
                      ),
                      child: PersonRoll(
                        session: widget.session,
                        table: widget.table,
                        roll: roll,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
    ],
  );
}

/// Comes down and bounces, unless the person wants less motion.
class _Falling extends StatelessWidget {
  const _Falling({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(
      begin: MediaQuery.disableAnimationsOf(context) ? 1 : 0,
      end: 1,
    ),
    duration: FallenDice.falls,
    curve: Curves.bounceOut,
    builder: (context, at, child) => Opacity(
      opacity: at.clamp(0, 1),
      child: Transform.translate(
        offset: Offset(0, (at - 1) * 160),
        child: child,
      ),
    ),
    child: child,
  );
}

/// The round picture of something that is no person.
class NamePicture extends StatelessWidget {
  const NamePicture(this.name, {super.key, this.size = 24});

  final String name;
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: ClipOval(
      child: SizedBox.square(
        dimension: size,
        child: Avatar(id: name, name: name, size: size),
      ),
    ),
  );
}
