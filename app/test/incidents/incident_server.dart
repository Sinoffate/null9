import 'package:null9/api/models.dart';

import '../permissions/open_app.dart';

/// A server that knows what to do when something breaks.
ServerDetails incidentServer({
  Set<String> held = const {...all, 'open_incidents'},
  bool hasIncidents = true,
  Set<String>? heldInRaids,
}) {
  final server = serverWith(held: held);
  return ServerDetails(
    id: server.id,
    name: server.name,
    seq: server.seq,
    ownerId: 'mako',
    permissions: server.permissions,
    roles: server.roles,
    groups: server.groups,
    channels: [
      ...server.channels,
      Channel(
        id: 'raids',
        name: 'raids',
        kind: ChannelKind.text,
        permissions: heldInRaids ?? held,
      ),
    ],
    hasPins: true,
    hasTasks: true,
    hasPermissionParts: true,
    hasIncidents: hasIncidents,
  );
}

/// The app on such a server, with everything to come turned on.
OpenApp openedWithIncidents({ServerDetails? server}) {
  final opened = OpenApp();
  opened.api.serverList = [server ?? incidentServer()];
  opened.settings
    ..isTestVersion = true
    ..triesNext = true
    ..triesLater = true;
  opened.api.incidents.onMessage = (message) => opened.live.event(
    'message_updated',
    opened.api.seq++ + 1000,
    message: message,
  );
  return opened;
}
