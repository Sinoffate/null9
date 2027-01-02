import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';

String votesText(int count) => count == 1 ? '1 vote' : '$count votes';

String votersText(int count) =>
    count == 1 ? '1 person voted' : '$count people voted';

/// Shows at once what the person chooses, and sends it. Quick presses send only the last
/// choice.
mixin SendsChoice<W extends StatefulWidget, T extends Object> on State<W> {
  /// What the person chose, until the server has taken it.
  T? wanted;
  bool _isSending = false;

  bool isSame(T a, T b);

  /// Throws an [ApiException].
  Future<void> send(T choice);

  void choose(T choice) {
    setState(() => wanted = choice);
    if (!_isSending) unawaited(_send());
  }

  /// Sends what the person chose, and again if they chose something else meanwhile.
  Future<void> _send() async {
    final messenger = ScaffoldMessenger.of(context);
    _isSending = true;
    try {
      T sent;
      do {
        sent = wanted!;
        await send(sent);
      } while (!isSame(sent, wanted!));
    } on ApiException catch (error) {
      if (messenger.mounted) {
        messenger.showSnackBar(SnackBar(content: Text(error.message)));
      }
    }
    _isSending = false;
    wanted = null;
    if (mounted) setState(() {});
  }
}

/// The frame of a poll among messages.
class PollCard extends StatelessWidget {
  const PollCard({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.textScalerOf(context).scale(16) * 32.5,
        ),
        margin: const EdgeInsets.only(top: 2),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
        decoration: BoxDecoration(
          border: Border.all(color: palette.line),
          borderRadius: palette.corners,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: children,
        ),
      ),
    );
  }
}

/// Says how many voted, and shows who chose what.
class VotersButton extends StatelessWidget {
  const VotersButton(this.voters, {super.key, required this.onPressed});

  final int voters;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => TextButton(
    style: TextButton.styleFrom(
      foregroundColor: context.palette.text,
      padding: const EdgeInsets.symmetric(horizontal: 4),
    ),
    onPressed: onPressed,
    child: Text(
      votersText(voters),
      style: const TextStyle(
        fontSize: 14,
        decoration: TextDecoration.underline,
      ),
    ),
  );
}

/// Says that something is a poll, or another vote.
class PollSign extends StatelessWidget {
  const PollSign(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final muted = context.palette.muted;
    return Row(
      spacing: 6,
      children: [
        Icon(Icons.notes, size: 16, color: muted),
        Expanded(
          child: Text(text, style: TextStyle(fontSize: 14, color: muted)),
        ),
      ],
    );
  }
}

/// Something to choose, with how many chose it.
class AnswerRow extends StatelessWidget {
  const AnswerRow({
    super.key,
    required this.text,
    required this.votes,
    required this.isMine,
    required this.share,
    this.hasMost = false,
    this.several = true,
    required this.onPressed,
  });

  /// As someone typed it.
  final String text;
  final int votes;

  /// Whether this person chose it.
  final bool isMine;

  /// How much of the row is filled, from 0 to 1.
  final double share;

  /// Whether nothing has more votes, once the poll is over.
  final bool hasMost;
  final bool several;

  /// Null where nobody can choose it.
  final VoidCallback? onPressed;

  IconData get _icon => switch ((several, isMine)) {
    (false, true) => Icons.check_circle_outline,
    (false, false) => Icons.circle_outlined,
    (true, true) => Icons.check_box_outlined,
    (true, false) => Icons.check_box_outline_blank,
  };

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isTouch = defaultTargetPlatform == TargetPlatform.android;
    final text = StreamerScope.safeText(context, this.text);
    return Semantics(
      container: true,
      enabled: onPressed != null,
      checked: isMine,
      inMutuallyExclusiveGroup: !several,
      onTap: onPressed,
      label: [
        text,
        votesText(votes),
        if (isMine) 'your choice',
        if (hasMost) 'most votes',
      ].join(', '),
      excludeSemantics: true,
      child: SelectionContainer.disabled(
        child: Material(
          type: MaterialType.transparency,
          shape: RoundedRectangleBorder(
            borderRadius: palette.corners,
            side: isMine
                ? BorderSide(color: palette.accent, width: 2)
                : BorderSide(color: palette.muted),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: Stack(
              children: [
                Positioned.fill(
                  child: FractionallySizedBox(
                    alignment: AlignmentDirectional.centerStart,
                    widthFactor: share,
                    child: ColoredBox(
                      // Keeps the text readable in every theme.
                      color: palette.text.withValues(alpha: 0.16),
                    ),
                  ),
                ),
                ConstrainedBox(
                  constraints: BoxConstraints(minHeight: isTouch ? 48 : 40),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        // An empty circle would look as if it could be pressed.
                        if (onPressed != null || isMine) ...[
                          Icon(
                            _icon,
                            size: 20,
                            color: isMine ? palette.accent : palette.muted,
                          ),
                          const SizedBox(width: 10),
                        ],
                        Expanded(
                          // Puts the second text below the first when there is little room.
                          child: Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 10,
                            children: [
                              Text(
                                text,
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: isMine || hasMost
                                      ? FontWeight.bold
                                      : null,
                                ),
                              ),
                              if (hasMost)
                                const Text(
                                  'Most votes',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text('$votes', style: const TextStyle(fontSize: 15)),
                      ],
                    ),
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
