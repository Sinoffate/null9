import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../photo_wall/models.dart';
import '../photo_wall/photo_wall_view.dart';
import '../state/session.dart';
import '../theme/palette.dart';

/// Where the tabs of the page "Memories" lead to.
typedef MemoryLinks = ({
  /// Opens a message in its channel.
  void Function(Message message) showMessage,

  /// Opens a picture of the photo wall. `isYearAgo` is for the one above the others.
  void Function(WallPicture picture, {required bool isYearAgo}) openPicture,
});

/// One tab of the page "Memories".
class MemoryTab {
  const MemoryTab({
    required this.name,
    required this.icon,
    required this.build,
  });

  final String name;
  final IconData icon;
  final Widget Function(Session session, MemoryLinks links) build;
}

final photosTab = MemoryTab(
  name: 'Photos',
  icon: Icons.image_outlined,
  build: (session, links) =>
      PhotoWallView(session: session, onOpen: links.openPicture),
);

/// Those that have something for this person on the server on screen.
List<MemoryTab> memoryTabs(Session session) => [
  if (session.hasUseForWall) photosTab,
];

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
  });

  final Session session;
  final List<MemoryTab> tabs;

  /// The first one if it is not among [tabs].
  final MemoryTab? selected;
  final void Function(MemoryTab tab) onSelected;
  final MemoryLinks links;

  @override
  Widget build(BuildContext context) {
    if (tabs.isEmpty) return const SizedBox.shrink();
    final palette = context.palette;
    final at = selected == null ? 0 : tabs.indexOf(selected!);
    final open = tabs[at < 0 ? 0 : at];
    final page = KeyedSubtree(
      key: ValueKey((session.serverId, open.name)),
      child: open.build(session, links),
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
