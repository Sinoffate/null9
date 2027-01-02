import '../permissions/names.dart';
import '../permissions/navigation.dart';
import '../permissions/ranks.dart';
import '../state/session.dart';
import 'setting.dart';

/// A setting of a server, for who may change it.
class ServerSetting extends Setting {
  const ServerSetting(
    super.name, {
    super.words,
    super.at,
    super.under,
    this.may = _anyone,
  });

  /// Whether the person sees it on its page.
  final bool Function(Session session) may;

  static bool _anyone(Session session) => true;
}

/// A part of a server's settings as the search knows it.
class ServerPart {
  const ServerPart(this.place, this.settings, {this.words = ''});

  final ServerPlace place;
  final List<ServerSetting> settings;

  /// Other words for the part itself.
  final String words;
}

bool _holds(Session session, String permission) =>
    session.server?.permissions.contains(permission) ?? false;
bool _manages(Session session) => _holds(session, 'manage_server');
bool _limits(Session session) => _holds(session, 'limit_shares');
bool _limitsCameras(Session session) =>
    _limits(session) && session.server?.cameraLimits != null;
bool _setsAway(Session session) =>
    (session.server?.knowsAway ?? false) && _holds(session, 'set_away_channel');

/// Everything in the settings of a server, for the search, as `appPages` has it for Null9's
/// own.
final serverParts = [
  const ServerPart(OverviewPlace(), words: 'general overview', [
    ServerSetting('Server name', words: 'rename title', may: _manages),
    ServerSetting(
      'Largest picture',
      words:
          'limits for shared screens resolution quality bandwidth 1080p '
          '1440p 4k',
      may: _limits,
    ),
    ServerSetting(
      'Most frames per second',
      words: 'limits for shared screens fps 60',
      may: _limits,
    ),
    ServerSetting(
      'Fastest for each shared screen',
      words: 'limits for shared screens bitrate bandwidth upload speed',
      may: _limits,
    ),
    ServerSetting(
      'Most viewers outside the call, for each shared screen',
      words: 'limits for shared screens watch audience bandwidth',
      may: _limitsViewers,
    ),
    ServerSetting(
      'Most cameras in a call',
      words: 'limits webcam video',
      may: _limitsCameras,
    ),
    ServerSetting(
      'Largest picture of a camera',
      words: 'limits webcam video resolution quality',
      may: _limitsCameras,
    ),
    ServerSetting(
      'Ask people not to record calls',
      words: 'recording privacy forbid allow',
      may: _switchesRecording,
    ),
    ServerSetting(
      'Move people who are away',
      words: 'afk idle inactive channel',
      may: _setsAway,
    ),
    ServerSetting(
      'Away channel',
      words: 'afk idle inactive move',
      at: 'Voice channel',
      under: 'Move people who are away',
      may: _setsAway,
    ),
    ServerSetting(
      'How long until someone counts as away',
      words: 'afk idle inactive minutes timeout after',
      at: 'After',
      under: 'Move people who are away',
      may: _setsAway,
    ),
    ServerSetting(
      'Role for whoever makes a temporary channel',
      words: 'temporary channels owner admin',
      may: _givesTemporary,
    ),
    ServerSetting(
      'Address of your Seerr',
      words: 'plex films series movies requests overseerr jellyseerr',
      may: _setsSeerr,
    ),
    ServerSetting(
      'Move in from Discord or TeamSpeak',
      words: 'import migrate copy channels roles template',
      may: _movesIn,
    ),
    ServerSetting(
      'Reports that only the host can read',
      words: 'abuse complaints',
      may: _hearsOfHostReports,
    ),
  ]),
  const ServerPart(
    EmojiPlace(),
    words: 'emotes emoticons smileys custom moving pictures animated tenor',
    [
      ServerSetting('Add emoji', words: 'upload emote custom picture'),
      ServerSetting(
        'Add a GIF',
        words: 'upload animated moving picture',
        at: 'GIFs',
      ),
    ],
  ),
  const ServerPart(PeoplePlace(), words: 'members users kick timeout owner', [
    ServerSetting('Find by name', words: 'search members users people'),
    ServerSetting('Banned', words: 'bans unban undo ban', may: _seesBans),
  ]),
  ServerPart(const RolesPlace(), words: 'permissions ranks groups admin', [
    const ServerSetting('Make a role', words: 'create new add', may: _ranks),
    const ServerSetting(
      'Role name',
      words: 'rename',
      under: 'Make a role',
      may: _ranks,
    ),
    const ServerSetting(
      'Color',
      words: 'colour of a role names',
      under: 'Make a role',
      may: _ranks,
    ),
    for (final row in permissionGroups(hasParts: true))
      ServerSetting(
        row.title,
        words: [
          'permission allow',
          for (final part in row.parts) '${part.onServer} ${part.alsoFor}',
        ].join(' '),
        under: 'Make a role',
        may: (session) => _knows(session, row.title),
      ),
  ]),
  const ServerPart(
    ChannelsPlace(),
    words: 'overrides exceptions private access locked',
    [
      ServerSetting('Channel or group', words: 'pick permissions private'),
      ServerSetting(
        'Exceptions for one person',
        words: 'override member add a person',
      ),
    ],
  ),
  const ServerPart(InvitesPlace(), words: 'invitations join link code', [
    ServerSetting('Invite works for', words: 'uses how many people limit'),
    ServerSetting('Invite ends after', words: 'expire expiry days'),
    ServerSetting(
      'They get the role',
      words: 'invite automatic role',
      may: _invitesWithRole,
    ),
    ServerSetting('Make invite', words: 'create link code new'),
  ]),
  const ServerPart(ReportsPlace(), words: 'abuse complaints moderation', []),
  const ServerPart(LogPlace(), words: 'audit history who changed what', []),
  const ServerPart(
    AccountsPlace(),
    words: 'login service sso single sign on tied oidc who signs in',
    [],
  ),
  const ServerPart(
    HealthPlace(),
    words: 'disk memory processor full space backups status load',
    [],
  ),
  const ServerPart(
    UpdatesPlace(),
    words: 'upgrade version patch notes changelog host',
    [],
  ),
];

bool _limitsViewers(Session session) =>
    _limits(session) && session.server?.maxViewers != null;
bool _switchesRecording(Session session) => _holds(session, 'switch_recording');
bool _givesTemporary(Session session) =>
    _manages(session) && (session.server?.knowsPlaceRoles ?? false);
bool _setsSeerr(Session session) =>
    session.triesNext &&
    _manages(session) &&
    (session.server?.knowsSeerr ?? false);
bool _movesIn(Session session) =>
    session.triesLater &&
    session.account.knowsMovingIn &&
    (_holds(session, 'make_channels') || _holds(session, 'manage_roles'));
bool _hearsOfHostReports(Session session) =>
    session.triesNext && session.isOwner;
bool _seesBans(Session session) => _holds(session, 'view_bans');
bool _ranks(Session session) => session.myRank > 0;
bool _invitesWithRole(Session session) =>
    session.server?.roles.any(session.mayGive) ?? false;

/// Whether the server has the permission in this row of the list.
bool _knows(Session session, String title) =>
    permissionGroups(hasParts: session.server?.hasPermissionParts ?? false)
        .any((row) => row.title == title);
