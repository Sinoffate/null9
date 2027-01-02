import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../big_screen/pick.dart';
import '../screens/call_places.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'call_teams.dart';

/// Asks someone who shares a screen whether they move too. Without an answer they stay.
Future<void> showMoveQuestion(BuildContext context, Session session) async {
  final asked = session.teams.question;
  await showCallWindow(context, _MoveWindow(session));
  // Closing it is an answer too, but only to what it asked.
  if (session.teams.question case final now? when now.to.id == asked?.to.id) {
    await session.teams.answer(go: false);
  }
}

class _MoveWindow extends StatefulWidget {
  const _MoveWindow(this.session);

  final Session session;

  @override
  State<_MoveWindow> createState() => _MoveWindowState();
}

class _MoveWindowState extends State<_MoveWindow> {
  // What it said last stays while it closes.
  late MoveQuestion? _question = widget.session.teams.question;

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_onChange);
    // It may be over by the time that a minimized window or a dark screen draws this.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _onChange();
    });
  }

  @override
  void dispose() {
    widget.session.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    final question = widget.session.teams.question;
    // Where it leads to another team by now, a new window asks. No press that was meant for
    // this one may answer that.
    if (question == null || question.to.id != _question?.to.id) {
      // Another window can be on top of this one.
      if (ModalRoute.of(context) case final route? when route.isActive) {
        Navigator.of(context).removeRoute(route);
      }
      return;
    }
    setState(() => _question = question);
  }

  void _answer({required bool go}) =>
      unawaited(widget.session.teams.answer(go: go));

  @override
  Widget build(BuildContext context) {
    final question = _question;
    if (question == null) return const SizedBox.shrink();
    final (:channel, :to, :by, :isSharing) = question;
    final session = widget.session;
    final name = by == session.account.id
        ? 'You'
        : session.nameOf(by, serverId: session.callServerId);
    final isBack = to.id == channel.id;
    return CallWindow(
      title: isSharing
          ? 'Stop sharing and move to ${to.name}?'
          : 'Move to ${to.name}?',
      actions: [
        TextButton(
          onPressed: () => _answer(go: true),
          child: const Text('Move'),
        ),
        Careful(
          child: FilledButton(
            autofocus: true,
            onPressed: () => _answer(go: false),
            child: const Text('Stay here'),
          ),
        ),
      ],
      children: [
        Semantics(
          liveRegion: true,
          child: Text(
            [
              if (isBack)
                '$name ${name == 'You' ? 'bring' : 'brings'} everyone back.'
              else
                '$name split the call into teams.',
              if (isSharing) 'Everyone who watches your screen loses it.',
            ].join(' '),
            style: const TextStyle(fontSize: 16, height: 1.5),
          ),
        ),
        Text(
          'Without an answer within a minute, you stay here.',
          style: TextStyle(fontSize: 15, color: context.palette.muted),
        ),
      ],
    );
  }
}
