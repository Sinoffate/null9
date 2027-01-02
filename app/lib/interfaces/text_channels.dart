import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../screens/channel_list.dart' show channelSections;
import '../screens/menu_parts.dart';
import '../state/session.dart';
import '../theme/reading.dart';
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
    for (final section in channelSections(session, server))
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

/// The name of [channel], and its unread messages. Where there is no room, the name is cut
/// before its end, because names such as raid-1 and raid-2 differ there.
class ChannelName extends StatelessWidget {
  const ChannelName(this.channel, {super.key, required this.style});

  final Channel channel;

  /// With a size and a colour.
  final TextStyle style;

  static const _end = 3;

  /// How wide it is in full.
  static double widthOf(
    BuildContext context,
    Channel channel,
    TextStyle style,
  ) {
    final words = TextPainter(
      text: TextSpan(
        text: unreadName(channel),
        style: ReadingScope.spaced(
          context,
          DefaultTextStyle.of(context).style.merge(style),
        ),
      ),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = words.width;
    words.dispose();
    // The badge around the number.
    return width + (channel.unread > 0 ? 14 : 0);
  }

  @override
  Widget build(BuildContext context) {
    final letters = channel.name.characters;
    final isLong = letters.length > _end * 2;
    return Tooltip(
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
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      isLong ? '${letters.skipLast(_end)}' : channel.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: style,
                    ),
                  ),
                  if (isLong)
                    Text(
                      '${letters.takeLast(_end)}',
                      maxLines: 1,
                      style: style,
                    ),
                ],
              ),
            ),
            if (channel.unread > 0)
              // In a badge, so that it does not read as the end of the name.
              DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(color: style.color!, width: 1.5),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  child: Text(
                    channel.unread > 99 ? '99+' : '${channel.unread}',
                    style: style.copyWith(fontSize: style.fontSize! - 2),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A button for each text channel, three in a row or two where names need the room, and a menu with all of them if there
/// are more than [most].
class TextChannelKeys extends StatelessWidget {
  const TextChannelKeys({
    super.key,
    required this.host,
    required this.most,
    required this.style,
    required this.padding,
    required this.builder,
  });

  final InterfaceHost host;
  final int most;

  /// Of the names in the buttons.
  final TextStyle style;

  /// What a button needs beside the name, on both sides together.
  final double padding;
  final Widget Function(Channel channel, VoidCallback onTap) builder;

  @override
  Widget build(BuildContext context) {
    final all = textChannels(host.session);
    final wanted = firstChannels(all, most, host.textChannel?.id);
    return LayoutBuilder(
      builder: (context, box) {
        const gap = 8.0;
        double widthWith(int inRow) =>
            (box.maxWidth - gap * (inRow - 1)) / inRow;
        final inRow =
            wanted.any(
              (channel) =>
                  ChannelName.widthOf(context, channel, style) >
                  widthWith(3) - padding,
            )
            ? 2
            : 3;
        // As many rows either way, because the messages need the height.
        final shown = firstChannels(
          all,
          most * inRow ~/ 3,
          host.textChannel?.id,
        );
        final width = widthWith(inRow);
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
  const AllChannels({super.key, required this.host, this.onOpened});

  final InterfaceHost host;
  final VoidCallback? onOpened;

  @override
  Widget build(BuildContext context) {
    final all = textChannels(host.session);
    return MenuAnchor(
      menuChildren: [
        for (final channel in all)
          MenuRow(
            icon: Icons.tag,
            text: unreadName(channel),
            onPressed: () {
              host.open(channel);
              onOpened?.call();
            },
          ),
      ],
      builder: (context, menu, _) => TextButton(
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        child: Text('All ${all.length} channels'),
      ),
    );
  }
}
