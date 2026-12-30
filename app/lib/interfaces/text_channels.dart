import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../screens/channel_list.dart' show channelSections;
import '../screens/menu_parts.dart';
import '../state/session.dart';
import 'interface_host.dart';

/// The name of [channel] with its number of unread messages.
String unreadName(Channel channel) => channel.unread == 0
    ? channel.name
    : '${channel.name} ${channel.unread > 99 ? '99+' : channel.unread}';

/// The same for a screen reader.
String spokenName(Channel channel) => [
  '${channel.name}, text channel',
  if (channel.mentions > 0) '${channel.mentions} mentions',
  if (channel.unread > 0) '${channel.unread} unread',
].join(', ');

/// The text channels of the server on screen, in the order of the list.
List<Channel> textChannels(Session session) => switch (session.server) {
  final server? => [
    for (final section in channelSections(server))
      for (final channel in section.channels)
        if (channel.kind == ChannelKind.text) channel,
  ],
  null => const [],
};

/// Those of [all] that get one of [most] places: the open one, then the unread ones, then
/// the others. They stay in the order of the list.
List<Channel> firstChannels(List<Channel> all, int most, String? openId) {
  if (all.length <= most) return all;
  int rank(Channel channel) => channel.id == openId
      ? 3
      : channel.mentions > 0
      ? 2
      : channel.unread > 0
      ? 1
      : 0;
  final byNeed = [...all]
    ..sort((a, b) {
      final need = rank(b) - rank(a);
      return need != 0 ? need : all.indexOf(a) - all.indexOf(b);
    });
  final first = byNeed.take(most).toSet();
  return [
    for (final channel in all)
      if (first.contains(channel)) channel,
  ];
}

/// The name of [channel], cut where there is no room, and its unread messages, never cut.
class ChannelName extends StatelessWidget {
  const ChannelName(this.channel, {super.key, this.style});

  final Channel channel;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: channel.name,
    excludeFromSemantics: true,
    child: Semantics(
      label: spokenName(channel),
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 5,
        children: [
          Flexible(
            child: Text(
              channel.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
          if (channel.unread > 0)
            Text(
              channel.unread > 99 ? '99+' : '${channel.unread}',
              style: style,
            ),
        ],
      ),
    ),
  );
}

/// A button for each text channel, three in a row, and a menu with all of them if there
/// are more than [most].
class TextChannelKeys extends StatelessWidget {
  const TextChannelKeys({
    super.key,
    required this.host,
    required this.most,
    required this.builder,
  });

  final InterfaceHost host;
  final int most;
  final Widget Function(Channel channel, VoidCallback onTap) builder;

  @override
  Widget build(BuildContext context) {
    final all = textChannels(host.session);
    final shown = firstChannels(all, most, host.textChannel?.id);
    return LayoutBuilder(
      builder: (context, box) {
        const gap = 8.0, inRow = 3;
        final width = (box.maxWidth - gap * (inRow - 1)) / inRow;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final channel in shown)
              SizedBox(
                width: width - 0.1,
                child: builder(channel, () => host.open(channel)),
              ),
            if (shown.length < all.length) AllChannels(host: host),
          ],
        );
      },
    );
  }
}

/// Opens a menu with every text channel.
class AllChannels extends StatelessWidget {
  const AllChannels({super.key, required this.host});

  final InterfaceHost host;

  @override
  Widget build(BuildContext context) {
    final all = textChannels(host.session);
    return MenuAnchor(
      menuChildren: [
        for (final channel in all)
          MenuRow(
            icon: Icons.tag,
            text: unreadName(channel),
            onPressed: () => host.open(channel),
          ),
      ],
      builder: (context, menu, _) => TextButton(
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        child: Text('All ${all.length} channels'),
      ),
    );
  }
}
