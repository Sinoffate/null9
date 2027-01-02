import 'package:material_ui/material_ui.dart';

import '../permissions/parts.dart';
import '../reactions/reaction_dialogs.dart' show ChosenEmoji, chooseEmoji;
import '../screens/parts.dart';
import '../state/session.dart';
import 'badge_api.dart';
import 'badge_parts.dart';

/// What is wrong with [text], of up to [most] characters. The server counts them the same way.
String? tooLong(String text, int most) =>
    text.trim().runes.length > most ? 'Up to $most characters fit.' : null;

/// Has the person make up a badge for the server on screen. Null if they did not.
Future<ServerBadge?> makeBadge(BuildContext context, Session session) async {
  final serverId = session.serverId!;
  ServerBadge? made;
  await showDialog<bool>(
    context: context,
    builder: (_) => _BadgeDialog(
      session: session,
      title: 'New badge',
      action: 'Make it',
      onDone: (symbol, name) async =>
          made = await session.api.badges.make(serverId, symbol, name),
    ),
  );
  return made;
}

/// Changes a badge that nobody was given yet. True once it is done.
Future<bool> changeBadge(
  BuildContext context,
  Session session,
  ServerBadge badge,
) async {
  final serverId = session.serverId!;
  return await showDialog<bool>(
        context: context,
        builder: (_) => _BadgeDialog(
          session: session,
          title: 'Change "${badge.name}"',
          action: 'Save',
          old: badge,
          onDone: (symbol, name) =>
              session.api.badges.change(serverId, badge.id, symbol, name),
        ),
      ) ??
      false;
}

class _BadgeDialog extends StatefulWidget {
  const _BadgeDialog({
    required this.session,
    required this.title,
    required this.action,
    required this.onDone,
    this.old,
  });

  final Session session;
  final String title;
  final String action;
  final ServerBadge? old;
  final Future<void> Function(ChosenEmoji symbol, String name) onDone;

  @override
  State<_BadgeDialog> createState() => _BadgeDialogState();
}

class _BadgeDialogState extends State<_BadgeDialog> {
  /// As on the server.
  static const _longest = 30;

  late final _name = TextEditingController(text: widget.old?.name);
  late ChosenEmoji? _symbol = widget.old?.symbol;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _choose() async {
    final session = widget.session;
    final chosen = await chooseEmoji(
      context,
      title: 'Choose an emoji',
      own: session.emojiOf(session.serverId),
      serverName: session.server?.name,
    );
    if (chosen != null && mounted) setState(() => _symbol = chosen);
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final symbol = _symbol;
    final name = _name.text.trim();
    final problem = tooLong(name, _longest);
    return ActionDialog(
      session: session,
      title: widget.title,
      action: widget.action,
      onAction: symbol == null || name.isEmpty || problem != null
          ? null
          : () => widget.onDone(symbol, name),
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            const ExcludeSemantics(
              child: Text('Emoji', style: TextStyle(fontSize: 15)),
            ),
            Tooltip(
              message: 'Choose an emoji',
              excludeFromSemantics: true,
              child: OutlinedButton(
                onPressed: _choose,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 4,
                  children: [
                    if (symbol == null)
                      const Icon(Icons.add_reaction_outlined)
                    else
                      BadgeSymbol(
                        symbol,
                        own: session.emojiOf(session.serverId),
                      ),
                    const Icon(
                      Icons.expand_more,
                      semanticLabel: 'Choose an emoji',
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        LabelledField(
          label: 'Name',
          controller: _name,
          autofocus: true,
          help: problem,
          onChanged: (_) => setState(() {}),
        ),
        const Muted(
          "Once someone has it, the name and the emoji can't be changed. So "
          'nobody finds a different badge on their profile.',
        ),
      ],
    );
  }
}
