import 'package:material_ui/material_ui.dart';

import '../events/event_words.dart';
import '../permissions/server_settings.dart';
import '../screens/menu_parts.dart';
import 'interface_host.dart';
import '../game_servers/game_server_words.dart' show gameServersIcon;

/// Leads to the pages that a scene has no picture for. They open in the normal view.
class ScenePages extends StatelessWidget {
  const ScenePages({
    super.key,
    required this.host,
    required this.colour,
    this.style,
  });

  final InterfaceHost host;
  final Color colour;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => MenuAnchor(
    menuChildren: [
      for (final (icon, text, page) in [
        (Icons.search, 'Search', InterfacePage.search),
        (Icons.forum_outlined, 'Threads', InterfacePage.threads),
        (Icons.monitor, 'Streams', InterfacePage.streams),
        if (host.session.hasEventsPage)
          (eventsIcon, 'Events', InterfacePage.events),
        if (host.session.hasGameServers)
          (gameServersIcon, 'Game servers', InterfacePage.gameServers),
        if (host.session.seerrAddress != null)
          (Icons.movie_outlined, 'Requests on Plex', InterfacePage.requests),
        (Icons.people_outline, 'People', InterfacePage.people),
        if (host.session.serverPlaces.isNotEmpty)
          (
            Icons.settings_outlined,
            'Server settings',
            InterfacePage.serverSettings,
          ),
      ])
        MenuRow(icon: icon, text: text, onPressed: () => host.openPage(page)),
    ],
    builder: (context, menu, _) => TextButton.icon(
      style: TextButton.styleFrom(
        foregroundColor: colour,
        iconColor: colour,
        minimumSize: const Size(48, 40),
      ),
      onPressed: () => menu.isOpen ? menu.close() : menu.open(),
      icon: const Icon(Icons.menu, size: 20),
      label: Text(
        'Pages',
        semanticsLabel: 'Pages: search, threads, streams and more',
        style: style,
      ),
    ),
  );
}
