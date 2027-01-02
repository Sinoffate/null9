import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../message_body/message_body.dart' show openInBrowser;
import '../permissions/parts.dart';
import '../theme/palette.dart';

/// How to turn news of games on. Never taken from the network.
final newsGuide = Uri.https(
  'github.com',
  '/Sinoffate/null9/blob/main/docs/self-hosting.md',
).replace(fragment: 'post-news-of-games');

/// Tells the host whether the server asks Steam, and how to change that. Only someone at the
/// machine can, so a password for the app is not enough to make it contact anyone.
class NewsHostCard extends StatelessWidget {
  const NewsHostCard({super.key, required this.isOn});

  final bool isOn;

  static const _line = 'NULL9_GAME_NEWS=on';

  Future<void> _copy(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    await Clipboard.setData(const ClipboardData(text: _line));
    messenger.showSnackBar(const SnackBar(content: Text('Line copied.')));
  }

  Future<void> _openGuide(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    bool isOpen;
    try {
      isOpen = await openInBrowser(newsGuide);
    } on PlatformException {
      isOpen = false;
    }
    if (isOpen) return;
    await Clipboard.setData(ClipboardData(text: '$newsGuide'));
    messenger.showSnackBar(
      const SnackBar(
        content: Text('Could not open a browser. The address is copied.'),
      ),
    );
  }

  List<Widget> _off(BuildContext context) => [
    Text.rich(
      const TextSpan(
        children: [
          TextSpan(
            text:
                'If you turn it on, people who manage a server can choose games, and '
                'a channel gets a post when one has an update. ',
          ),
          TextSpan(
            text: 'Your server then asks Steam,',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          TextSpan(
            text:
                ' at api.steampowered.com. Steam sees its internet address and the '
                'chosen games, and nothing about people.',
          ),
        ],
      ),
      style: TextStyle(fontSize: 15, color: context.palette.muted),
    ),
    const Text(
      'To turn it on, add this line to settings.env on the machine and start the '
      'server again:',
      style: TextStyle(fontSize: 15),
    ),
    Container(
      padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
      decoration: BoxDecoration(
        color: context.palette.code,
        borderRadius: context.palette.corners,
      ),
      child: Row(
        spacing: 8,
        children: [
          const Expanded(
            child: SelectableText(
              _line,
              style: TextStyle(fontSize: 15, fontFamily: Palette.codeFont),
            ),
          ),
          OutlinedButton.icon(
            onPressed: () => unawaited(_copy(context)),
            icon: const Icon(Icons.copy_outlined, size: 18),
            label: const Text('Copy'),
          ),
        ],
      ),
    ),
    Align(
      alignment: Alignment.centerLeft,
      child: OutlinedButton.icon(
        onPressed: () => unawaited(_openGuide(context)),
        icon: const Icon(Icons.open_in_new, size: 18),
        label: const Text('Open the guide'),
      ),
    ),
  ];

  static const _on = [
    Muted(
      'Only about games that someone chose, at most every 30 minutes for each. '
      'Without a chosen game, it asks nothing.',
      size: 15,
    ),
    Muted(
      'To turn it off, set NULL9_GAME_NEWS=off in settings.env and start the '
      'server again.',
      size: 15,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.panel,
        borderRadius: palette.corners,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Row(
            spacing: 6,
            children: [
              const Expanded(child: SectionTitle('News of games')),
              Icon(
                isOn ? Icons.check_circle_outline : Icons.info_outline,
                size: 18,
                color: palette.muted,
              ),
              Text(
                isOn ? 'On' : 'Off',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          Text(
            isOn
                ? 'Your server asks Steam'
                : "Your server doesn't contact Steam",
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          if (isOn) ..._on else ..._off(context),
        ],
      ),
    );
  }
}
