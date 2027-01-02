import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../state/session.dart';
import '../state/settings.dart';
import 'channel_list.dart';

/// The channel that a person put beside the open one, kept for each server on this device.
///
/// Only the person puts one there, or takes it away. Moving to it swaps the two, so that
/// nothing is on screen twice and nothing is lost.
class Beside {
  Beside(this._session, this._settings) {
    _session.addListener(_onSession);
    _onSession();
  }

  final Session _session;
  final Settings _settings;

  /// The channel that was open last, by server.
  final Map<String, String?> _open = {};

  /// From this width of the window on, two channels and a thread have enough room.
  static const leastWindow = 1800.0;

  static String _name(String serverId) => 'beside.$serverId';

  String? _idIn(String serverId) => _settings.choice<String>(_name(serverId));

  /// Null if there is none, or if this person can't see it now.
  Channel? get channel {
    final server = _session.server;
    if (server == null) return null;
    final id = _idIn(server.id);
    return id == _session.channel?.id ? null : _session.channelHere(id);
  }

  void show(Channel channel) {
    _session.timelineOf(channel);
    _settings.setChoice(_name(_session.serverId!), channel.id);
  }

  void close() => _settings.setChoice(_name(_session.serverId!), null);

  void _onSession() {
    final serverId = _session.serverId;
    final open = _session.channel?.id;
    if (serverId == null || open == null) return;
    final before = _open[serverId];
    _open[serverId] = open;
    if (before != null && before != open && _idIn(serverId) == open) {
      _settings.setChoice(_name(serverId), before);
    }
  }

  void dispose() => _session.removeListener(_onSession);
}

/// Asks which channel to open beside the open one.
class BesideButton extends StatelessWidget {
  const BesideButton({super.key, required this.session, required this.beside});

  final Session session;
  final Beside beside;

  @override
  Widget build(BuildContext context) {
    final open = {session.channel?.id, beside.channel?.id};
    final channels = [
      for (final section in channelSections(session, session.server!))
        for (final channel in section.channels)
          if (!open.contains(channel.id)) channel,
    ];
    if (channels.isEmpty) return const SizedBox();
    return MenuAnchor(
      menuChildren: [
        for (final channel in channels)
          MenuItemButton(
            leadingIcon: Icon(
              channel.kind == ChannelKind.voice
                  ? Icons.volume_up_outlined
                  : Icons.tag,
              size: 18,
            ),
            onPressed: () => beside.show(channel),
            child: Text(channel.name),
          ),
      ],
      builder: (context, menu, _) => IconButton(
        tooltip: 'Open a channel beside this one',
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        icon: const Icon(Icons.vertical_split_outlined),
      ),
    );
  }
}
