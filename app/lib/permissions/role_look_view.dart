import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../screens/channel_list.dart' show ListButton, channelSections;
import '../screens/channel_look.dart' show ChannelIcon;
import '../theme/palette.dart';
import 'names.dart';
import 'navigation.dart';
import 'parts.dart';
import 'ranks.dart';
import 'role_look.dart';

const _lookIcon = Icons.visibility_outlined;

/// Shows the server as someone with a role sees it, with what was changed on the page.
class SeeItLikeThis extends StatefulWidget {
  const SeeItLikeThis({super.key, required this.from});

  /// Null while it can't be pressed.
  final LookFrom Function()? from;

  @override
  State<SeeItLikeThis> createState() => _SeeItLikeThisState();
}

class _SeeItLikeThisState extends State<SeeItLikeThis> {
  RoleLook? _look;

  @override
  void dispose() {
    // The changes went with the page.
    if (_look case final look?) {
      WidgetsBinding.instance.addPostFrameCallback((_) => look.end());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final from = widget.from;
    return OutlinedButton.icon(
      onPressed: from == null
          ? null
          : () => _look = ServerNavigation.lookOf(context)?.call(from()),
      icon: const Icon(_lookIcon, size: 20),
      label: const Text('See it like this'),
    );
  }
}

/// Says on top of the window as whom the person looks. [onBack] ends it.
class LookBar extends StatelessWidget {
  const LookBar({super.key, required this.look, required this.onBack});

  final RoleLook look;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final ink = palette.onAccent;
    return Material(
      color: palette.accent,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
        child: Row(
          spacing: 12,
          children: [
            Icon(_lookIcon, size: 20, color: ink),
            Expanded(
              child: DefaultTextStyle.merge(
                style: TextStyle(fontSize: 16, color: ink),
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Text(
                      'You are looking as ',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    _Roles(look: look, ink: ink),
                    Text(
                      look.from.hasChanges
                          ? 'With your changes, which are not saved yet.'
                          : 'As it is saved now.',
                    ),
                  ],
                ),
              ),
            ),
            OutlinedButton(
              autofocus: true,
              style: OutlinedButton.styleFrom(
                foregroundColor: ink,
                side: BorderSide(color: ink),
              ),
              onPressed: onBack,
              child: const Text('Back'),
            ),
          ],
        ),
      ),
    );
  }
}

/// The name in the bar, which opens the list of roles to look as.
class _Roles extends StatelessWidget {
  const _Roles({required this.look, required this.ink});

  final RoleLook look;
  final Color ink;

  @override
  Widget build(BuildContext context) => MenuAnchor(
    menuChildren: [
      const Padding(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Text(
          'Look as someone with',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
      ),
      for (final role in look.choices)
        CheckboxMenuButton(
          value: look.roleIds.contains(role.id),
          closeOnActivate: false,
          onChanged: (isIn) => look.setRole(role.id, isIn: isIn!),
          child: Text(role.name),
        ),
      const Padding(
        padding: EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: Muted("Everyone's rights always count too."),
      ),
    ],
    builder: (context, menu, _) => TextButton(
      style: TextButton.styleFrom(
        foregroundColor: ink,
        padding: const EdgeInsets.symmetric(horizontal: 4),
      ),
      onPressed: look.choices.isEmpty
          ? null
          : () => menu.isOpen ? menu.close() : menu.open(),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              look.who,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.normal,
                decoration: TextDecoration.underline,
              ),
            ),
          ),
          const Icon(
            Icons.expand_more,
            size: 20,
            semanticLabel: 'Choose roles',
          ),
        ],
      ),
    ),
  );
}

/// What a mark says, with a sign and a word, so that no one needs the color.
class _Mark extends StatelessWidget {
  const _Mark(this.mark, {required this.isInList});

  final LookMark mark;
  final bool isInList;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final (icon, word, colour) = switch (mark) {
      LookMark.same => (null, '', null),
      LookMark.isNew => (
        Icons.add,
        'New',
        isInList ? palette.listAccent : palette.warning,
      ),
      LookMark.gone => (
        Icons.close,
        'Gone',
        isInList ? palette.listDanger : palette.danger,
      ),
      LookMark.changed => (
        Icons.tune,
        'Changed',
        isInList ? palette.listMuted : palette.muted,
      ),
    };
    if (icon == null) return const SizedBox.shrink();
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        Icon(icon, size: 16, color: colour),
        Flexible(
          child: Text(
            word,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.bold,
              color: colour,
            ),
          ),
        ),
      ],
    );
  }
}

String _spoken(String name, LookMark mark) => switch (mark) {
  LookMark.same => name,
  LookMark.isNew => '$name, new',
  LookMark.gone => '$name, gone',
  LookMark.changed => '$name, changed',
};

/// The channels that someone with the roles would see, in place of the person's own list.
class LookedChannels extends StatelessWidget {
  const LookedChannels({super.key, required this.look, this.isPhone = false});

  final RoleLook look;
  final bool isPhone;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final session = look.session;
    final server = session.server;
    if (look.seen == null || server == null) {
      return isPhone ? LookedPage(look: look) : const SizedBox.shrink();
    }
    final openId = isPhone ? null : look.openId ?? look.bestId;
    Widget row(String id, String name, Widget icon, LookMark mark) =>
        ListButton(
          leading: icon,
          text: name,
          mayCut: true,
          label: _spoken(name, mark),
          isStruck: mark == LookMark.gone,
          colour: id == openId ? palette.listText : palette.listMuted,
          isBold: id == openId,
          isSelected: id == openId,
          trailing: mark == LookMark.same ? null : _Mark(mark, isInList: true),
          onTap: () => look.open(id),
        );
    final sections = [
      for (final section in channelSections(server))
        (
          section.group == null
              ? section.title
              : session.pathOf(section.group!),
          [...section.channels.where(look.shows)],
        ),
    ];
    return Material(
      type: MaterialType.transparency,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(10, 10, 10, 16),
        children: [
          if (isPhone) ..._news(look),
          row(
            RoleLook.wholeServer,
            'The whole server',
            Icon(Icons.dns_outlined, size: 18, color: palette.listMuted),
            look.serverMark,
          ),
          for (final (title, channels) in sections)
            if (channels.isNotEmpty) ...[
              Semantics(
                header: true,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(12, palette.headingTop, 12, 6),
                  child: Text(
                    title,
                    style: TextStyle(fontSize: 14, color: palette.listMuted),
                  ),
                ),
              ),
              for (final channel in channels)
                row(
                  channel.id,
                  channel.name,
                  ChannelIcon(
                    kind: channel.kind,
                    emoji: channel.emoji,
                    colour: channel.color,
                  ),
                  look.markOf(channel),
                ),
            ],
          if (isPhone && look.seen!.after.channels.isEmpty)
            Padding(padding: const EdgeInsets.all(12), child: _NoChannel(look)),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 16, 12, 0),
            child: Text(
              "Channels that you can't see yourself are left out.",
              style: TextStyle(fontSize: 14, color: palette.listMuted),
            ),
          ),
        ],
      ),
    );
  }
}

/// What counts for all of it: that it is from before, or that the changes do nothing.
List<Widget> _news(RoleLook look) => [
  if (look.isOld)
    _Said(
      icon: Icons.info_outline,
      title: 'Someone just changed the permissions',
      text: 'What you see is from before.',
      action: FilledButton(
        onPressed: look.load,
        child: const Text('Load it again'),
      ),
    ),
  if (look.from.hasChanges && look.seen!.before.isSameAs(look.seen!.after))
    _Said(
      icon: Icons.check_circle_outline,
      title: 'Your changes make no difference for ${look.who}',
      text: 'Another role or a channel decides this.',
    ),
];

/// One channel as someone with the roles would have it, without its messages.
class LookedPage extends StatelessWidget {
  const LookedPage({super.key, required this.look, this.onBack});

  final RoleLook look;

  /// To the list, on a phone.
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final seen = look.seen;
    if (seen == null) {
      return Center(
        child: look.isLoading
            ? const Text('Loading…')
            : _Framed(
                icon: Icons.warning_amber_rounded,
                title: 'This could not be loaded',
                text: [
                  look.problem!,
                  if (look.from.hasChanges) 'Your changes are still there.',
                ].join(' '),
                action: OutlinedButton(
                  onPressed: look.load,
                  child: const Text('Try again'),
                ),
              ),
      );
    }
    final id = look.openId ?? look.bestId;
    final channel = look.session.channelOf(id);
    final isShown = channel != null && look.shows(channel);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            key: ValueKey(id),
            padding: palette.page(top: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 16,
              children: [
                Row(
                  children: [
                    if (onBack case final onBack?)
                      IconButton(
                        tooltip: 'All channels',
                        onPressed: onBack,
                        icon: const Icon(Icons.arrow_back),
                      ),
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(
                          isShown ? channel.name : 'The whole server',
                          style: palette.heading(palette.titleSize),
                        ),
                      ),
                    ),
                  ],
                ),
                if (onBack == null) ..._news(look),
                if (isShown)
                  ..._channel(channel)
                else ...[
                  if (seen.after.channels.isEmpty && onBack == null)
                    _NoChannel(look),
                  ..._server(),
                ],
              ],
            ),
          ),
        ),
        if (isShown && look.markOf(channel) != LookMark.gone)
          _Closing(_couldWrite(channel)),
      ],
    );
  }

  List<Widget> _channel(Channel channel) {
    final mark = look.markOf(channel);
    final then = look.seen!.before.channels[channel.id] ?? const <String>{};
    if (mark == LookMark.gone) {
      return [
        _Said(
          icon: Icons.close,
          title: '${look.whoFirst} would no longer see ${channel.name}',
          text: 'Now they can read there.',
        ),
      ];
    }
    return [
      if (mark == LookMark.isNew)
        _Said(
          icon: Icons.warning_amber_rounded,
          title: '${look.whoFirst} could read this channel',
          text: "Now they can't. Your changes open it.",
        ),
      SectionTitle('What ${look.who} can do here'),
      _Rights([
        for (final permission
            in look.session.permissionRows.forPlace(channel.kind).each)
          (
            permission.here,
            then.contains(permission.name),
            look.seen!.after.channels[channel.id]!.contains(permission.name),
          ),
      ]),
    ];
  }

  List<Widget> _server() => [
    SectionTitle('What ${look.who} can do in the whole server'),
    _Rights([
      for (final permission in look.session.permissionRows.each)
        if (!permission.fitsPlaces)
          (
            permission.onServer,
            look.seen!.before.permissions.contains(permission.name),
            look.seen!.after.permissions.contains(permission.name),
          ),
    ]),
  ];

  String _couldWrite(Channel channel) {
    final may = look.seen!.after.channels[channel.id]!;
    final can = look.from.hasChanges ? 'could' : 'can';
    final cannot = look.from.hasChanges ? 'could not' : "can't";
    if (channel.kind == ChannelKind.voice) {
      return !may.contains('connect')
          ? '${look.whoFirst} $cannot join here'
          : may.contains('speak')
          ? '${look.whoFirst} $can join and talk here'
          : '${look.whoFirst} $can join here, but not talk';
    }
    return '${look.whoFirst} ${may.contains('send_messages') ? can : cannot} '
        'write here. This is a picture, so there are no messages in it';
  }
}

/// Each permission, and whether they had it before and have it with the changes.
class _Rights extends StatelessWidget {
  const _Rights(this.rights);

  final List<(String, bool, bool)> rights;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Column(
          children: [
            for (final (words, before, after) in rights)
              MergeSemantics(
                child: Container(
                  constraints: const BoxConstraints(minHeight: 40),
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(color: palette.line)),
                  ),
                  child: Row(
                    spacing: 12,
                    children: [
                      Icon(
                        after ? Icons.check : Icons.close,
                        size: 18,
                        color: after ? palette.text : palette.muted,
                        semanticLabel: after ? 'Can' : "Can't",
                      ),
                      Expanded(
                        child: Text(
                          words,
                          style: TextStyle(
                            fontSize: 16,
                            color: after ? palette.text : palette.muted,
                          ),
                        ),
                      ),
                      if (before != after)
                        _Mark(
                          after ? LookMark.isNew : LookMark.gone,
                          isInList: false,
                        ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// In place of the box for a new message.
class _Closing extends StatelessWidget {
  const _Closing(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      margin: EdgeInsets.fromLTRB(palette.inset, 0, palette.inset, 14),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: palette.line),
        borderRadius: palette.corners,
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 8,
        children: [
          Icon(_lookIcon, size: 16, color: palette.muted),
          Flexible(child: Muted(text)),
        ],
      ),
    );
  }
}

class _NoChannel extends StatelessWidget {
  const _NoChannel(this.look);

  final RoleLook look;

  @override
  Widget build(BuildContext context) => _Framed(
    icon: _lookIcon,
    title: '${look.whoFirst} sees no channel',
    text: 'Turn on "See channels and read them", or open one for this role.',
  );
}

/// A sentence in the middle of a frame, for when there is nothing else to show.
class _Framed extends StatelessWidget {
  const _Framed({
    required this.icon,
    required this.title,
    required this.text,
    this.action,
  });

  final IconData icon;
  final String title;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: palette.main,
          border: Border.all(color: palette.line),
          borderRadius: palette.corners,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 10,
          children: [
            Icon(icon, size: 28, color: palette.text),
            Text(
              title,
              textAlign: TextAlign.center,
              style: palette.heading(18, colour: palette.text),
            ),
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15, color: palette.muted),
            ),
            ?action,
          ],
        ),
      ),
    );
  }
}

/// Something that the person should notice about what they see.
class _Said extends StatelessWidget {
  const _Said({
    required this.icon,
    required this.title,
    required this.text,
    this.action,
  });

  final IconData icon;
  final String title;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: palette.panel,
          borderRadius: palette.corners,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            Icon(icon, size: 20, color: palette.text),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: palette.text,
                    ),
                  ),
                  Muted(text, size: 15),
                  if (action case final action?)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: action,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
