import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../aside/aside_parts.dart';
import '../profiles/person_picture.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'call_signs.dart';

const handIcon = Icons.back_hand_outlined;
const breakIcon = Icons.local_cafe_outlined;

/// Blue, because a break asks nobody for anything.
const _breakBlue = Color(0xFF9CCBFF);

/// The hand and the break of someone, and that they stepped aside, which stand before the signs about their microphone.
/// Whoever places these also says [signWords], for screen readers.
List<Widget> handAndBreak(
  BuildContext context, {
  required int? hand,
  required int? breakMinutes,
  required bool isAside,
  bool isOnBar = false,

  /// Whether there is room for how long the break has been.
  bool hasTime = false,
}) => [
  if (hand != null) HandSign(hand),
  if (breakMinutes != null)
    BreakSign(breakMinutes, isOnBar: isOnBar, hasTime: hasTime),
  if (isAside) AsideSign(isOnBar: isOnBar),
];

/// The same in words, such as "hand up, 2nd".
List<String> signWords({
  required int? hand,
  required int? breakMinutes,
  required bool isAside,
}) => [
  if (hand != null) 'Hand up, ${inOrder(hand)}',
  if (breakMinutes != null) breakWords(breakMinutes),
  if (isAside) asideWords,
];

/// A raised hand with its place among the others.
class HandSign extends StatelessWidget {
  const HandSign(this.place, {super.key});

  final int place;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Tooltip(
      message: 'Hand up, ${inOrder(place)}',
      excludeFromSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: palette.accent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            Icon(handIcon, size: 14, color: palette.onAccent),
            Text(
              '$place',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: palette.onAccent,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A cup for someone who is back soon.
class BreakSign extends StatelessWidget {
  const BreakSign(
    this.minutes, {
    super.key,
    required this.isOnBar,
    this.hasTime = false,
  });

  final int minutes;
  final bool isOnBar;
  final bool hasTime;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final colour = isOnBar
        ? palette.onList(_breakBlue)
        : palette.onMain(_breakBlue);
    final time = hasTime ? awayTime(minutes) : null;
    return Tooltip(
      message: breakWords(minutes),
      excludeFromSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          Icon(breakIcon, size: 16, color: colour),
          if (time != null)
            Text(time, style: TextStyle(fontSize: 13, color: colour)),
        ],
      ),
    );
  }
}

/// Runs [action] and shows why it did not work out.
Future<void> _attempt(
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

/// How many hands are up in this person's own call, and whose. Nothing while there is none.
/// A press opens the list of all of them.
class HandsUp extends StatelessWidget {
  const HandsUp({super.key, required this.session, required this.channel});

  final Session session;
  final Channel channel;

  static const _mostPictures = 4;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session.signs,
    builder: (context, _) {
      final signs = session.signs;
      final hands = signs.hands;
      if (hands.isEmpty) return const SizedBox.shrink();
      final palette = context.palette;
      final title = hands.length == 1
          ? '1 hand up'
          : '${hands.length} hands up';
      final mayLower = channel.may('mute_members');
      return MenuAnchor(
        menuChildren: [
          // The menu scrolls by itself when there are many.
          for (final hand in hands)
            _HandRow(
              session: session,
              channel: channel,
              hand: hand,
              onLower: hand.userId == session.account.id || mayLower
                  ? () => unawaited(
                      _attempt(context, () => signs.lower(hand.userId)),
                    )
                  : null,
            ),
        ],
        builder: (context, menu, _) => LayoutBuilder(
          builder: (context, box) {
            // The numbers beside the names stay, so the pictures can go.
            final hasPictures = box.maxWidth >= 330 && !hasLargeText(context);
            return Align(
              alignment: AlignmentDirectional.centerStart,
              heightFactor: 1,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: palette.panel,
                  foregroundColor: palette.text,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                onPressed: () => menu.isOpen ? menu.close() : menu.open(),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 8,
                  children: [
                    const Icon(handIcon, size: 18),
                    Flexible(
                      child: Text(title, semanticsLabel: '$title, show whose'),
                    ),
                    if (hasPictures)
                      ExcludeSemantics(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 6,
                          children: [
                            for (final hand in hands.take(_mostPictures)) ...[
                              Text(
                                '${hand.place}',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: palette.muted,
                                ),
                              ),
                              PersonPicture(
                                id: hand.userId,
                                name: session.nameIn(channel.id, hand.userId),
                                size: 24,
                              ),
                            ],
                            if (hands.length > _mostPictures)
                              Text(
                                'and ${hands.length - _mostPictures} more',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.normal,
                                  color: palette.muted,
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      );
    },
  );
}

class _HandRow extends StatelessWidget {
  const _HandRow({
    required this.session,
    required this.channel,
    required this.hand,
    required this.onLower,
  });

  final Session session;
  final Channel channel;
  final ({String userId, int place}) hand;

  /// Null for who may not lower it.
  final VoidCallback? onLower;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final name = session.nameIn(channel.id, hand.userId);
    final isMine = hand.userId == session.account.id;
    return Container(
      width: 280,
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.only(left: 12, right: 4),
      child: Row(
        children: [
          Expanded(
            child: MergeSemantics(
              child: Row(
                spacing: 12,
                children: [
                  SizedBox(
                    width: 20,
                    child: Text(
                      '${hand.place}',
                      style: TextStyle(color: palette.muted),
                    ),
                  ),
                  PersonPicture(id: hand.userId, name: name, size: 28),
                  Flexible(
                    child: Text(
                      isMine ? '$name (you)' : name,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (onLower case final lower?)
            isMine
                ? TextButton(onPressed: lower, child: const Text('Lower'))
                : IconButton(
                    tooltip: "Lower $name's hand",
                    onPressed: lower,
                    icon: const Icon(Icons.close, size: 18),
                  ),
        ],
      ),
    );
  }
}

/// The two buttons on the page of the call. Nothing on a server that knows neither.
class SignButtons extends StatelessWidget {
  const SignButtons({super.key, required this.session, this.isPhone = false});

  final Session session;

  /// Shorter words, so that both fit beside each other.
  final bool isPhone;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session.signs,
    builder: (context, _) {
      final signs = session.signs;
      if (!signs.isOffered) return const SizedBox.shrink();
      Widget button(
        IconData icon,
        String text,
        VoidCallback onPressed, {
        required bool isOn,
      }) => Semantics(
        toggled: isOn,
        child: isOn
            ? FilledButton.tonalIcon(
                onPressed: onPressed,
                icon: Icon(icon),
                label: Text(text),
              )
            : OutlinedButton.icon(
                onPressed: onPressed,
                icon: Icon(icon),
                label: Text(text),
              ),
      );
      return Wrap(
        spacing: 12,
        runSpacing: 6,
        children: [
          button(
            handIcon,
            handText(signs, isShort: isPhone),
            signs.toggleHand,
            isOn: signs.isHandUp,
          ),
          button(
            breakIcon,
            breakText(signs, isShort: isPhone),
            signs.toggleBreak,
            isOn: signs.isAway,
          ),
        ],
      );
    },
  );
}

/// What the button about the hand does now.
String handText(CallSigns signs, {bool isShort = false}) => !signs.isHandUp
    ? 'Raise hand'
    : isShort
    ? 'Lower hand'
    : 'Lower my hand';

/// What the button about the break does now.
String breakText(CallSigns signs, {bool isShort = false}) => signs.isAway
    ? "I'm back"
    : isShort
    ? 'Back soon'
    : 'Be right back';

/// This person's own hand and break, on the panel of the call.
class OwnSigns extends StatelessWidget {
  const OwnSigns({super.key, required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session.signs,
    builder: (context, _) {
      final signs = session.signs;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (signs.isHandUp)
            _Line(
              icon: handIcon,
              text: switch (signs.place) {
                final place? => 'Your hand is up, ${inOrder(place)}',
                null => 'Your hand is up',
              },
              action: 'Lower',
              label: 'Lower my hand',
              onAction: signs.toggleHand,
            )
          else if (signs.loweredBy case final name?)
            _Line(icon: handIcon, text: '$name lowered your hand'),
          if (signs.isAway)
            _Line(
              icon: breakIcon,
              text: breakWords(signs.breakMinutes),
              action: "I'm back",
              onAction: signs.toggleBreak,
            ),
          if (signs.problem case final problem?)
            _Line(
              icon: Icons.warning_amber_rounded,
              text: problem,
              isProblem: true,
              action: signs.tryAgain == null ? null : 'Try again',
              onAction: signs.tryAgain,
            ),
        ],
      );
    },
  );
}

class _Line extends StatelessWidget {
  const _Line({
    required this.icon,
    required this.text,
    this.action,
    this.label,
    this.onAction,
    this.isProblem = false,
  });

  final IconData icon;
  final String text;
  final String? action;

  /// What a screen reader says for [action], where that is too short.
  final String? label;
  final VoidCallback? onAction;
  final bool isProblem;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final colour = isProblem ? palette.listDanger : palette.listText;
    final isTouch = Theme.of(context).platform == TargetPlatform.android;
    return Row(
      spacing: 6,
      children: [
        Icon(icon, size: 16, color: colour),
        Expanded(
          child: Text(text, style: TextStyle(fontSize: 14, color: colour)),
        ),
        if (action case final action?)
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: colour,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              minimumSize: Size(48, isTouch ? 48 : 24),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: onAction,
            child: Text(
              action,
              semanticsLabel: label ?? action,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.normal,
                decoration: TextDecoration.underline,
              ),
            ),
          ),
      ],
    );
  }
}

/// What Null9 asks about a hand or a break, between the signs and the buttons of the call.
class SignQuestionPanel extends StatelessWidget {
  const SignQuestionPanel({
    super.key,
    required this.session,
    required this.stopCamera,
    required this.stopSharing,
  });

  final Session session;
  final VoidCallback? stopCamera;
  final VoidCallback? stopSharing;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session.signs,
    builder: (context, _) {
      final signs = session.signs;
      final question = signs.question;
      if (question == null) return const SizedBox.shrink();
      final palette = context.palette;
      final (title, text, no, yes, act) = switch (question) {
        SignQuestion.lowerHand => (
          'Lower your hand?',
          'You have just talked.',
          'Keep it up',
          'Lower it',
          signs.toggleHand,
        ),
        SignQuestion.camera => (
          'Your camera is still on',
          'Others can see the room.',
          'Leave it on',
          'Turn it off',
          stopCamera,
        ),
        SignQuestion.share => (
          'You are still sharing',
          'Others can see your screen.',
          'Go on',
          'Stop sharing',
          stopSharing,
        ),
      };
      return Semantics(
        container: true,
        liveRegion: true,
        explicitChildNodes: true,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: palette.panel,
            borderRadius: palette.corners,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 4,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: palette.text,
                ),
              ),
              Text(text, style: TextStyle(fontSize: 14, color: palette.muted)),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton(onPressed: signs.leaveAsIs, child: Text(no)),
                  FilledButton(onPressed: act, child: Text(yes)),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}
