import 'package:material_ui/material_ui.dart';

import '../activity/activity_text.dart';
import '../activity/game_activity.dart';
import '../api/models.dart';
import '../permissions/models.dart';
import '../permissions/person_menu.dart';
import '../permissions/ranks.dart';
import '../profiles/person_name.dart';
import '../profiles/person_picture.dart';
import '../profiles/profile_window.dart';
import '../state/channel_people.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../status/person_status.dart';
import '../status/status_look.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'menu_gestures.dart';

/// Who is on the server on screen, or who of them can see [channel]: first who is online, under
/// their highest role that is not hidden, then who is not.
class PeopleList extends StatefulWidget {
  const PeopleList({
    super.key,
    required this.session,
    required this.settings,
    this.channel,
    this.isOnList = false,
    this.padding = EdgeInsets.zero,
  });

  final Session session;
  final Settings settings;
  final Channel? channel;

  /// Whether it stands on the colour of the channel list.
  final bool isOnList;
  final EdgeInsets padding;

  @override
  State<PeopleList> createState() => _PeopleListState();
}

class _PeopleListState extends State<PeopleList> {
  static const _folded = 'people.offline_folded';

  late final ChannelPeople _people = widget.session.channelPeople;

  /// The rows on screen, each with all that it was built from. Flutter skips a widget that
  /// is the same object as before, and most changes in the app touch nobody's row.
  /// Whatever a row shows must be in there, or come from something that the row listens to.
  final Map<String, (Object, _Person)> _rows = {};

  /// [heading] is the role that the row stands under.
  _Person _row(Member member, {required bool isDim, Role? heading}) {
    final session = widget.session;
    final role = session.colourRoleOf(member.id);
    final activity = session.activityOf(member.id);
    final status = session.statusOf(member.id);
    final namesRole =
        role != null &&
        role.id != heading?.id &&
        !(role.isHiddenInList ?? false);
    final from = (
      member,
      role,
      namesRole,
      activity,
      status,
      widget.isOnList,
      isDim,
    );
    if (_rows[member.id] case (final old, final row) when old == from) {
      return row;
    }
    final row = _Person(
      key: ValueKey(member.id),
      member: member,
      isMe: member.id == session.account.id,
      role: role,
      namesRole: namesRole,
      activity: activity,
      status: status,
      isOnList: widget.isOnList,
      isDim: isDim,
      onMenu: _openMenu,
    );
    _rows[member.id] = (from, row);
    return row;
  }

  final _menu = MenuController();
  final _anchor = GlobalKey();

  /// Whose menu was opened last. One menu does for all the rows.
  String? _menuOf;

  void _openMenu(String userId, Offset position) {
    if (personActions(context, widget.session, userId).isEmpty) return;
    setState(() => _menuOf = userId);
    // Its entries are built first.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final box = _anchor.currentContext?.findRenderObject() as RenderBox?;
      if (!mounted || box == null) return;
      _menu.open(position: box.globalToLocal(position));
    });
  }

  @override
  void initState() {
    super.initState();
    if (widget.channel case final channel?) _people.show(channel.id);
  }

  @override
  void didUpdateWidget(PeopleList old) {
    super.didUpdateWidget(old);
    if (old.channel?.id == widget.channel?.id) return;
    if (widget.channel case final channel?) _people.show(channel.id);
    if (old.channel case final channel?) _people.hide(channel.id);
  }

  @override
  void dispose() {
    if (widget.channel case final channel?) _people.hide(channel.id);
    super.dispose();
  }

  Widget _note(String text) => Padding(
    padding: widget.padding,
    child: Text(
      text,
      style: TextStyle(
        fontSize: 14,
        color: widget.isOnList
            ? context.palette.listMuted
            : context.palette.muted,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.session, widget.settings, _people]),
    builder: (context, _) {
      final PeopleList(:session, :settings, :channel, :isOnList, :padding) =
          widget;
      final viewers = channel == null ? null : _people.of(channel.id);
      if (channel != null && viewers == null) {
        return _note(
          _people.hasFailed(channel.id)
              ? 'Who can see ${channel.name} could not be loaded. Trying again '
                    'soon.'
              : 'Loading…',
        );
      }
      final byRole = <String, List<Member>>{};
      final others = <Member>[];
      final offline = <Member>[];
      for (final member in session.members) {
        if (viewers != null && !viewers.contains(member.id)) continue;
        if (!session.isOnline(member.id)) {
          offline.add(member);
        } else if (session.listRoleOf(member.id) case final role?) {
          (byRole[role.id] ??= []).add(member);
        } else {
          others.add(member);
        }
      }
      // Nobody is offline before the server said who is online.
      final isKnown = session.onlineCount != null;
      final isFolded = isKnown && (settings.choice<bool>(_folded) ?? false);
      // Some of them left.
      if (_rows.length > session.memberCount) _rows.clear();
      Widget people(List<Member> members, {bool isDim = false, Role? heading}) {
        // So that a row moves when someone above it comes or goes, and is not made again.
        late final places = {
          for (final (at, member) in members.indexed) member.id: at,
        };
        return SliverList.builder(
          itemCount: members.length,
          findChildIndexCallback: (key) =>
              places[(key as ValueKey<String>).value],
          itemBuilder: (_, index) =>
              _row(members[index], isDim: isDim, heading: heading),
        );
      }

      // With a key, so that its rows stay when a group above it comes or goes.
      Widget group(String title, List<Member> members, {Role? heading}) =>
          SliverMainAxisGroup(
            key: ValueKey((heading?.id,)),
            slivers: [
              SliverToBoxAdapter(
                child: _Title('$title, ${members.length}', isOnList: isOnList),
              ),
              people(members, heading: heading),
            ],
          );

      final list = CustomScrollView(
        slivers: [
          SliverPadding(
            padding: padding,
            sliver: SliverMainAxisGroup(
              slivers: [
                if (channel != null)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.only(
                        bottom: context.palette.hasShortRows ? 4 : 8,
                      ),
                      child: Text(
                        'People who can see ${channel.name}',
                        style: TextStyle(
                          fontSize: 14,
                          color: isOnList
                              ? context.palette.listMuted
                              : context.palette.muted,
                        ),
                      ),
                    ),
                  ),
                for (final role in session.server?.roles ?? const <Role>[])
                  if (byRole[role.id] case final members?)
                    group(role.name, members, heading: role),
                if (others.isNotEmpty)
                  group(byRole.isEmpty ? 'Online' : 'Others online', others),
                if (offline.isNotEmpty) ...[
                  if (isKnown)
                    SliverToBoxAdapter(
                      child: _Title(
                        'Offline, ${offline.length}',
                        isOnList: isOnList,
                        isFolded: isFolded,
                        onTap: () =>
                            settings.setChoice(_folded, isFolded ? null : true),
                      ),
                    ),
                  if (!isFolded) people(offline, isDim: isKnown),
                ],
              ],
            ),
          ),
        ],
      );
      return Stack(
        children: [
          Positioned.fill(child: list),
          if (_menuOf case final userId?)
            Positioned(
              top: 0,
              left: 0,
              child: PersonMenu(
                session: session,
                userId: userId,
                controller: _menu,
                child: SizedBox(key: _anchor),
              ),
            ),
        ],
      );
    },
  );
}

class _Title extends StatelessWidget {
  const _Title(
    this.text, {
    required this.isOnList,
    this.isFolded = false,
    this.onTap,
  });

  final String text;
  final bool isOnList;
  final bool isFolded;

  /// Folds and unfolds the people below it. Null if that cannot be done.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final colour = isOnList ? palette.listMuted : palette.muted;
    final title = Padding(
      padding: EdgeInsets.symmetric(vertical: palette.hasShortRows ? 4 : 8),
      child: Row(
        children: [
          Expanded(
            child: Text(text, style: TextStyle(fontSize: 14, color: colour)),
          ),
          if (onTap != null)
            Icon(
              isFolded ? Icons.expand_more : Icons.expand_less,
              size: 20,
              color: colour,
            ),
        ],
      ),
    );
    return Semantics(
      header: true,
      button: onTap != null,
      expanded: onTap == null ? null : !isFolded,
      child: onTap == null
          ? title
          : Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: palette.corners,
                onTap: onTap,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight:
                        Theme.of(context).platform == TargetPlatform.android
                        ? 48
                        : 0,
                  ),
                  child: title,
                ),
              ),
            ),
    );
  }
}

class _Person extends StatelessWidget {
  const _Person({
    super.key,
    required this.member,
    required this.isMe,
    required this.role,
    required this.namesRole,
    required this.activity,
    required this.status,
    required this.isOnList,
    required this.isDim,
    required this.onMenu,
  });

  final Member member;
  final bool isMe;

  /// The role whose colour the name has.
  final Role? role;

  /// Whether the row says the name of [role]. Not when the heading above does, or when the role
  /// is hidden.
  final bool namesRole;

  /// What they play, if they want others to know.
  final GameActivity? activity;
  final PersonStatus status;
  final bool isOnList;
  final bool isDim;

  /// Opens what can be done about them, at a place on the screen.
  final void Function(String userId, Offset position) onMenu;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final roleColour = isOnList
        ? palette.roleOnList(role?.color)
        : palette.roleOnMain(role?.color);
    final isShort = palette.hasShortRows;
    final isTouch = Theme.of(context).platform == TargetPlatform.android;
    final name = isMe ? '${member.displayName} (you)' : member.displayName;
    final username = '@${member.username}';
    final roleName = namesRole ? role?.name : null;
    // Says the role in words too, for whoever cannot tell the colours apart.
    final hidesUsername = isMe && StreamerScope.hidesDetails(context);
    final about = [if (!hidesUsername) username, ?roleName].join(', ');
    final big = TextStyle(
      fontSize: 16,
      color: isOnList ? palette.listText : palette.text,
    );
    final small = TextStyle(
      fontSize: 13,
      color: isOnList ? palette.listMuted : palette.muted,
    );
    Widget line(String text, TextStyle style) =>
        Text(text, style: style, maxLines: 1, overflow: TextOverflow.ellipsis);
    // Their own words come first, because they chose them. The profile has both.
    final below = switch (activity) {
      _ when status.line.isNotEmpty => StatusLine(status.line, style: small),
      final activity? => line(playing(activity), small),
      null => null,
    };
    final spoken = nameWithSign(name, status.availability);
    Widget nameText({int? maxLines, TextOverflow? overflow}) => PersonName(
      name,
      id: member.id,
      style: big,
      roleColour: roleColour,
      isOnList: isOnList,
      semanticsLabel: spoken,
      maxLines: maxLines,
      overflow: overflow,
    );
    final row = MenuGestures(
      onOpen: (position) => onMenu(member.id, position),
      child: MergeSemantics(
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: palette.corners,
            onTap: () => showProfile(context, member.id),
            child: Container(
              constraints: BoxConstraints(minHeight: isTouch ? 48 : 0),
              padding: EdgeInsets.symmetric(vertical: isShort ? 3 : 5),
              child: Row(
                spacing: isShort ? 9 : 11,
                children: [
                  // Only the picture, so that the name stays easy to read.
                  Opacity(
                    opacity: isDim ? 0.45 : 1,
                    child: WithStatusSign(
                      availability: status.availability,
                      size: isShort ? 24 : 30,
                      back: isOnList ? palette.list : palette.main,
                      child: PersonPicture(
                        id: member.id,
                        name: member.displayName,
                        size: isShort ? 24 : 30,
                      ),
                    ),
                  ),
                  Expanded(
                    child: isShort
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                spacing: 6,
                                children: [
                                  Expanded(
                                    child: Row(
                                      spacing: 6,
                                      children: [
                                        Flexible(
                                          flex: 3,
                                          child: nameText(
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        // Someone could take the name of another person,
                                        // but not their username.
                                        if (!hidesUsername &&
                                            member.displayName.toLowerCase() !=
                                                member.username.toLowerCase())
                                          Flexible(
                                            flex: 2,
                                            child: line(username, small),
                                          ),
                                      ],
                                    ),
                                  ),
                                  if (roleName case final roleName?)
                                    ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        maxWidth: 88,
                                      ),
                                      child: line(roleName, small),
                                    ),
                                ],
                              ),
                              ?below,
                            ],
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              nameText(),
                              if (about.isNotEmpty) Text(about, style: small),
                              ?below,
                            ],
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return isShort || status.line.isNotEmpty
        ? Tooltip(
            message: [
              member.displayName,
              if (about.isNotEmpty) about,
              if (status.line.isNotEmpty)
                StreamerScope.safeText(context, status.line),
              if (activity case final activity?) playing(activity),
            ].join('\n'),
            waitDuration: const Duration(milliseconds: 500),
            child: row,
          )
        : row;
  }
}
