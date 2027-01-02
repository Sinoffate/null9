import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../activity/activity_text.dart';
import '../api/models.dart';
import '../api/null9_api.dart';
import '../badges/badges_on_profile.dart';
import '../direct/direct_messages.dart';
import '../direct/direct_parts.dart';
import '../friends/friend_actions.dart';
import '../permissions/ranks.dart';
import '../pokes/poke_dialog.dart';
import '../reports/report_window.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../status/person_status.dart';
import '../status/status_look.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'banner.dart';
import 'person_name.dart';
import 'person_picture.dart';

/// Whether there is something to show about this person: they are on the server on screen.
bool hasProfile(Session session, String userId) =>
    session.memberOf(userId) != null;

/// Shows what someone says about themselves.
Future<void> showProfile(BuildContext context, String userId) {
  final session = context
      .getInheritedWidgetOfExactType<ProfileScope>()!
      .notifier!;
  return showDialog<void>(
    context: context,
    builder: (_) => ProfileWindow(session: session, userId: userId),
  );
}

class ProfileWindow extends StatefulWidget {
  const ProfileWindow({super.key, required this.session, required this.userId});

  final Session session;
  final String userId;

  @override
  State<ProfileWindow> createState() => _ProfileWindowState();
}

class _ProfileWindowState extends State<ProfileWindow> {
  late final StreamSubscription<String> _changes;
  late final StreamSubscription<void> _reconnections;
  Profile? _profile;
  ApiException? _problem;

  @override
  void initState() {
    super.initState();
    _changes = widget.session.profileChanges.listen((userId) {
      if (userId == widget.userId) unawaited(_load());
    });
    _reconnections = widget.session.reconnections.listen((_) => _load());
    unawaited(_load());
  }

  @override
  void dispose() {
    unawaited(_changes.cancel());
    unawaited(_reconnections.cancel());
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _problem = null);
    Profile? profile;
    ApiException? problem;
    try {
      profile = await widget.session.api.profile(widget.userId);
    } on ApiException catch (error) {
      problem = error;
    }
    if (!mounted) return;
    setState(() {
      _problem = problem;
      _profile = profile ?? _profile;
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.session, widget.session.friends]),
    builder: (context, _) {
      final ProfileWindow(:session, :userId) = widget;
      final palette = context.palette;
      final muted = TextStyle(fontSize: 16, color: palette.muted);
      final name = session.nameOf(userId);
      final isMe = userId == session.account.id;
      final username = _profile?.username ?? session.memberOf(userId)?.username;
      final roles = session.rolesOf(userId);
      final status = session.statusOf(userId);
      final banner = ProfileScope.of(context)?.showsBanners ?? false
          ? session.bannerOf(userId)
          : null;
      final picture = WithStatusSign(
        availability: status.availability,
        size: BannerHeader.pictureSize,
        back: palette.panel,
        child: PersonPicture(
          id: userId,
          name: name,
          size: BannerHeader.pictureSize,
          isLarge: true,
        ),
      );
      final words = [
        Semantics(
          header: true,
          child: PersonName(
            isMe ? '$name (you)' : name,
            id: userId,
            style: palette.heading(20),
            roleColour: palette.roleOnMain(session.colourRoleOf(userId)?.color),
          ),
        ),
        // Nobody else can have it, unlike the name and the picture.
        if (username != null && !(isMe && StreamerScope.hidesDetails(context)))
          Text('@$username', style: muted),
        if (status.availability != Availability.online)
          Row(
            spacing: 8,
            children: [
              Icon(availabilityIcon(status.availability), size: 18),
              Flexible(
                child: Text(
                  status.availability.title,
                  style: const TextStyle(fontSize: 16),
                ),
              ),
            ],
          ),
      ];
      final header = banner == null
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 16,
              children: [
                picture,
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: words,
                  ),
                ),
              ],
            )
          : BannerHeader(
              banner: ProfileBanner(BannerImage(session.banners, banner)),
              picture: picture,
              words: words,
              onClose: () => Navigator.pop(context),
            );
      final rest = [
        if (status.line.isNotEmpty) StatusPanel(status: status),
        if (session.activityOf(userId) case final activity?)
          ActivityPanel(activity: activity),
        if (_profile case Profile(:final about) when about.isNotEmpty)
          SelectableText(about, style: const TextStyle(fontSize: 16)),
        if (_problem case final problem?)
          // An older server has no profiles, and that is no problem.
          if (problem.problem != ApiProblem.notFound)
            Note(
              text: problem.message,
              isBelow: true,
              action: OutlinedButton(
                onPressed: _load,
                child: const Text('Try again'),
              ),
            ),
        if (roles.isNotEmpty)
          Text(
            '${roles.length == 1 ? 'Role' : 'Roles'}: '
            '${[for (final role in roles) role.name].join(', ')}',
            style: muted,
          ),
        if (session.triesLater)
          BadgesOnProfile(session: session, userId: userId),
        if (isMe)
          Text(
            session.triesLater
                ? 'You can change your profile in the settings, under Profile.'
                : 'You can change your profile in the settings, under Account.',
            style: muted,
          ),
      ];
      return AlertDialog(
        scrollable: true,
        // The banner goes from one edge to the other.
        contentPadding: banner == null ? null : EdgeInsets.zero,
        clipBehavior: banner == null ? Clip.none : Clip.antiAlias,
        content: SizedBox(
          width: banner == null ? 360 : 360 + BannerHeader.inset * 2,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              header,
              if (banner == null)
                ...rest
              else if (rest.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: BannerHeader.inset,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 16,
                    children: rest,
                  ),
                ),
            ],
          ),
        ),
        actions: [
          if (friendAction(context, session, userId, name) case final action?)
            action.isEnd
                ? TextButton(onPressed: action.act, child: Text(action.text))
                : OutlinedButton(
                    onPressed: action.act,
                    child: Text(action.text),
                  ),
          if (session.readyDirect case final direct? when !isMe) ...[
            TextButton(
              onPressed: () => unawaited(
                session.hasBlocked(userId)
                    ? tryDirect(
                        context,
                        () =>
                            session.setWhispersBlocked(userId, blocked: false),
                      )
                    : showBlock(
                        context,
                        session,
                        DirectPerson(
                          id: userId,
                          name: name,
                          username: username ?? '',
                        ),
                      ),
              ),
              child: Text(session.hasBlocked(userId) ? 'Unblock' : 'Block'),
            ),
            FilledButton(
              onPressed: () => session.showChat(direct.chatWith(userId)),
              child: const Text('Message'),
            ),
          ],
          if (session.mayPoke(userId))
            OutlinedButton(
              onPressed: () => unawaited(
                showPokeDialog(
                  context,
                  session,
                  serverId: session.serverId!,
                  userId: userId,
                  name: name,
                ),
              ),
              child: const Text('Poke'),
            ),
          if (session.mayReport(userId))
            TextButton(
              onPressed: () => unawaited(
                showReportWindow(context, session, ReportedPerson(userId)),
              ),
              child: const Text('Report…'),
            ),
          if (banner == null)
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
        ],
      );
    },
  );
}
