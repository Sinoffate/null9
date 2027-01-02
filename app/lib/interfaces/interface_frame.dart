import 'package:material_ui/material_ui.dart';

import '../direct/direct_messages.dart';
import '../screens/channel_list.dart' show CountBadge;
import '../screens/menu_parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import '../welcome/server_menu.dart';
import 'app_interface.dart';

/// Stands above every interface, so that the way back never depends on one.
class InterfaceBar extends StatelessWidget {
  const InterfaceBar({
    super.key,
    required this.session,
    required this.onSettings,
    required this.onNormal,
    required this.onJoining,
    this.onDirect,
    this.isPhone = false,
  });

  final Session session;
  final VoidCallback onSettings;

  /// Shows the page of a server that the person is not in yet.
  final void Function(String serverId) onJoining;

  /// Leads to the private conversations. Null where there are none.
  final VoidCallback? onDirect;
  final bool isPhone;

  /// Null where the interface has a button of its own for that.
  final VoidCallback? onNormal;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final style = TextButton.styleFrom(
      foregroundColor: palette.listText,
      iconColor: palette.listText,
      minimumSize: Size(48, isPhone ? 48 : 32),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      textStyle: TextStyle(fontFamily: palette.buttonFont, fontSize: 14),
    );
    final others = [
      for (final server in session.servers)
        if (server.id != session.serverId) server,
    ];
    final name = session.server?.name ?? '';
    // The other servers, and what this one says.
    final actions = welcomeActions(context, session);
    final joinings = session.joinings.all;
    final hasNews = others.any((server) => session.hasUnread(server.id));
    return Material(
      color: palette.bar,
      child: Padding(
        padding: EdgeInsets.only(
          left: 8,
          right: 8,
          top: isPhone ? MediaQuery.paddingOf(context).top : 0,
        ),
        child: Row(
          spacing: 4,
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: others.isEmpty && joinings.isEmpty && actions.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            color: palette.listMuted,
                          ),
                        ),
                      )
                    : MenuAnchor(
                        menuChildren: [
                          for (final server in others)
                            MenuItemButton(
                              onPressed: () => session.selectServer(server.id),
                              child: Text(
                                session.hasUnread(server.id)
                                    ? '${server.name}, unread'
                                    : server.name,
                              ),
                            ),
                          for (final joining in joinings)
                            MenuItemButton(
                              onPressed: () => onJoining(joining.serverId),
                              child: Text(
                                '${joining.serverName}, you are not in yet',
                              ),
                            ),
                          for (final action in actions) MenuRow.of(action),
                        ],
                        builder: (context, menu, _) => TextButton.icon(
                          style: style,
                          iconAlignment: IconAlignment.end,
                          onPressed: () =>
                              menu.isOpen ? menu.close() : menu.open(),
                          icon: const Icon(Icons.expand_more, size: 18),
                          label: Text(
                            hasNews ? '$name, unread on others' : name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
              ),
            ),
            if (onDirect != null)
              if (session.direct case final direct?)
                ListenableBuilder(
                  listenable: direct,
                  builder: (context, _) => _direct(
                    palette,
                    direct.chats
                        .where((chat) => chat.state == DirectState.open)
                        .fold(0, (sum, chat) => sum + chat.unread),
                  ),
                ),
            if (isPhone)
              IconButton(
                tooltip: 'Null9 settings',
                color: palette.listText,
                onPressed: onSettings,
                icon: const Icon(Icons.settings_outlined),
              )
            else
              TextButton.icon(
                style: style,
                onPressed: onSettings,
                icon: const Icon(Icons.settings_outlined, size: 18),
                label: const Text('Settings', semanticsLabel: 'Null9 settings'),
              ),
            if (onNormal != null)
              // Large text can need two lines on a phone.
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: MediaQuery.sizeOf(context).width * 0.6,
                ),
                child: TextButton.icon(
                  style: style,
                  onPressed: onNormal,
                  icon: const Icon(Icons.web_asset, size: 18),
                  label: const Text('Normal view'),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _direct(Palette palette, int unread) => IconButton(
    tooltip: unread == 0
        ? 'Direct messages'
        : 'Direct messages, $unread unread',
    color: palette.listText,
    constraints: BoxConstraints(minWidth: 48, minHeight: isPhone ? 48 : 32),
    onPressed: onDirect,
    icon: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        Icon(Icons.mail_outline, size: isPhone ? null : 18),
        if (unread > 0) ExcludeSemantics(child: CountBadge(unread)),
      ],
    ),
  );
}

/// Stands above the normal view while that is open in place of [interface].
class NormalForNow extends StatelessWidget {
  const NormalForNow({
    super.key,
    required this.interface,
    required this.problem,
    required this.fits,
    required this.onBack,
  });

  final AppInterface interface;

  /// Why it can't be shown at all, if so.
  final String? problem;

  /// Whether the window is large enough for it.
  final bool fits;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final name = interface.name;
    return Semantics(
      container: true,
      liveRegion: problem != null,
      child: ColoredBox(
        color: palette.bar,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: Row(
            spacing: 12,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text(
                    problem ??
                        (fits
                            ? 'This page has the layout of the normal view.'
                            : 'The window is too small for $name.'),
                    style: TextStyle(fontSize: 14, color: palette.listMuted),
                  ),
                ),
              ),
              if (fits && problem == null)
                TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: palette.listText,
                    iconColor: palette.listText,
                    minimumSize: const Size(48, 32),
                  ),
                  onPressed: onBack,
                  icon: const Icon(Icons.arrow_back, size: 18),
                  label: Text('Back to $name'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Lets an [InterfaceGuard] notice what can't be built. Called once, when the app starts.
///
/// Flutter puts its own sign of an error in place of such a part, and has one way for the
/// whole app to change that sign.
void watchInterfaces() {
  final before = ErrorWidget.builder;
  ErrorWidget.builder = (details) => _Broken(child: before(details));
}

/// Calls [onBroken] when something in [child] can't be built. Needs [watchInterfaces].
class InterfaceGuard extends StatefulWidget {
  const InterfaceGuard({
    super.key,
    required this.onBroken,
    required this.child,
  });

  final VoidCallback onBroken;
  final Widget child;

  @override
  State<InterfaceGuard> createState() => _InterfaceGuardState();
}

class _InterfaceGuardState extends State<InterfaceGuard> {
  bool _isBroken = false;

  void _report() {
    if (_isBroken) return;
    _isBroken = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onBroken();
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// In place of what can't be built, anywhere in the app.
class _Broken extends StatelessWidget {
  const _Broken({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    // Nothing above it if the rest of the app has the error, such as a dialog.
    context.findAncestorStateOfType<_InterfaceGuardState>()?._report();
    return child;
  }
}
