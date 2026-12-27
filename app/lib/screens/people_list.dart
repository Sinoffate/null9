import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../permissions/models.dart';
import '../permissions/ranks.dart';
import '../profiles/person_picture.dart';
import '../profiles/profile_window.dart';
import '../state/channel_people.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../theme/palette.dart';

/// Who is on the server on screen, or who of them can see [channel]: first who is online,
/// then who is not.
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
      final online = <Member>[];
      final offline = <Member>[];
      for (final member in session.members) {
        if (viewers != null && !viewers.contains(member.id)) continue;
        (session.isOnline(member.id) ? online : offline).add(member);
      }
      // Nobody is offline before the server said who is online.
      final isKnown = session.onlineCount != null;
      final isFolded = isKnown && (settings.choice<bool>(_folded) ?? false);
      Widget people(List<Member> members, {bool isDim = false}) =>
          SliverList.builder(
            itemCount: members.length,
            itemBuilder: (_, index) => _Person(
              member: members[index],
              isMe: members[index].id == session.account.id,
              role: session.colourRoleOf(members[index].id),
              isOnList: isOnList,
              isDim: isDim,
            ),
          );
      return CustomScrollView(
        slivers: [
          SliverPadding(
            padding: padding,
            sliver: SliverMainAxisGroup(
              slivers: [
                if (channel != null)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 8),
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
                if (online.isNotEmpty) ...[
                  SliverToBoxAdapter(
                    child: _Title(
                      'Online, ${online.length}',
                      isOnList: isOnList,
                    ),
                  ),
                  people(online),
                ],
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
      padding: const EdgeInsets.symmetric(vertical: 8),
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
    required this.member,
    required this.isMe,
    required this.role,
    required this.isOnList,
    required this.isDim,
  });

  final Member member;
  final bool isMe;

  /// The role whose colour the name has.
  final Role? role;
  final bool isOnList;
  final bool isDim;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final colour = isOnList
        ? palette.roleOnList(role?.color) ?? palette.listText
        : palette.roleOnMain(role?.color) ?? palette.text;
    return MergeSemantics(
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: palette.corners,
          onTap: () => showProfile(context, member.id),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              spacing: 11,
              children: [
                // Only the picture, so that the name stays easy to read.
                Opacity(
                  opacity: isDim ? 0.45 : 1,
                  child: PersonPicture(
                    id: member.id,
                    name: member.displayName,
                    size: 30,
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isMe
                            ? '${member.displayName} (you)'
                            : member.displayName,
                        style: TextStyle(fontSize: 16, color: colour),
                      ),
                      Text(
                        // Says the role in words too, for whoever cannot tell the
                        // colours apart.
                        ['@${member.username}', ?role?.name].join(', '),
                        style: TextStyle(
                          fontSize: 13,
                          color: isOnList ? palette.listMuted : palette.muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
