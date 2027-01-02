import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../photo_wall/models.dart';
import '../photo_wall/photo_wall_view.dart';
import '../quotes/quotes_view.dart';
import '../state/session.dart';
import '../stats/stats_view.dart';
import '../theme/palette.dart';

/// Where the tabs of the page "Memories" lead to.
typedef MemoryLinks = ({
  /// Opens a message in its channel.
  void Function(Message message) showMessage,

  /// Opens a picture of the photo wall. `isYearAgo` is for the one above the others.
  void Function(WallPicture picture, {required bool isYearAgo}) openPicture,

  /// Opens the setting that shows others which game this person plays.
  VoidCallback changeGames,
});

/// One tab of the page "Memories".
class MemoryTab {
  const MemoryTab({
    required this.name,
    required this.icon,
    required this.build,
    this.buttons,
  });

  final String name;
  final IconData icon;

  /// With `hasBar`, there is no room beside the title of the page.
  final Widget Function(
    Session session,
    MemoryLinks links, {
    required bool hasBar,
  })
  build;

  /// What can be done there. They are beside the title of the page, or with `isBar` in a bar
  /// below it. Null for nothing.
  final Widget Function(
    Session session,
    MemoryLinks links, {
    required bool isBar,
  })?
  buttons;
}

final photosTab = MemoryTab(
  name: 'Photos',
  icon: Icons.image_outlined,
  build: (session, links, {required hasBar}) =>
      PhotoWallView(session: session, onOpen: links.openPicture),
);

final quotesTab = MemoryTab(
  name: 'Quotes',
  icon: Icons.format_quote,
  build: (session, links, {required hasBar}) =>
      QuotesView(session: session, onShowMessage: links.showMessage),
  buttons: (session, links, {required isBar}) => QuoteButtons(
    session: session,
    onShowMessage: links.showMessage,
    isBar: isBar,
  ),
);

final statsTab = MemoryTab(
  name: 'Stats',
  icon: Icons.bar_chart,
  build: (session, links, {required hasBar}) => StatsView(
    session: session,
    onChangeGames: links.changeGames,
    hasBar: hasBar,
  ),
  // In a narrow window the page has them on top.
  buttons: (session, links, {required isBar}) =>
      isBar ? const SizedBox.shrink() : StatsButtons(session: session),
);

/// Those that have something for this person on the server on screen.
List<MemoryTab> memoryTabs(Session session) => [
  if (session.hasUseForWall) photosTab,
  if (session.hasUseForQuotes) quotesTab,
  if (session.showsStats) statsTab,
];

/// The one of [tabs] that is open. The first one if [selected] is not among them.
MemoryTab? openMemoryTab(List<MemoryTab> tabs, MemoryTab? selected) =>
    tabs.contains(selected) ? selected : tabs.firstOrNull;

/// What the page is called, and the line that leads to it.
const memoriesName = 'Memories';

/// What a server remembers of its people, with a tab for each kind.
class MemoriesView extends StatelessWidget {
  const MemoriesView({
    super.key,
    required this.session,
    required this.tabs,
    required this.selected,
    required this.onSelected,
    required this.links,
    this.hasBar = false,
  });

  final Session session;
  final List<MemoryTab> tabs;

  /// Whether the buttons of the open tab are below it.
  final bool hasBar;

  /// The first one if it is not among [tabs].
  final MemoryTab? selected;
  final void Function(MemoryTab tab) onSelected;
  final MemoryLinks links;

  @override
  Widget build(BuildContext context) {
    final open = openMemoryTab(tabs, selected);
    if (open == null) return const SizedBox.shrink();
    final palette = context.palette;
    final view = KeyedSubtree(
      key: ValueKey((session.serverId, open.name)),
      child: open.build(session, links, hasBar: hasBar),
    );
    final buttons = hasBar ? open.buttons : null;
    final page = buttons == null
        ? view
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: view),
              buttons(session, links, isBar: true),
            ],
          );
    if (tabs.length == 1) return page;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: palette.inset),
          child: DefaultTabController(
            key: ValueKey(tabs.map((tab) => tab.name).join(' ')),
            length: tabs.length,
            initialIndex: tabs.indexOf(open),
            child: TabBar(
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              labelColor: palette.text,
              unselectedLabelColor: palette.muted,
              indicatorColor: palette.accent,
              dividerColor: palette.line,
              onTap: (index) => onSelected(tabs[index]),
              tabs: [
                for (final tab in tabs)
                  Tab(
                    child: Row(
                      spacing: 8,
                      children: [Icon(tab.icon, size: 18), Text(tab.name)],
                    ),
                  ),
              ],
            ),
          ),
        ),
        Expanded(child: page),
      ],
    );
  }
}
