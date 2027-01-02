import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../profiles/person_picture.dart';
import '../screens/menu_parts.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'person_status.dart';
import 'status_look.dart';
import 'status_window.dart';

/// What to say when a status was not saved. The server explains only what it refused.
String statusProblem(ApiException error) => switch (error.problem) {
  ApiProblem.refused ||
  ApiProblem.gone ||
  ApiProblem.notReady ||
  ApiProblem.tooFast => error.message,
  _ => 'Your status was not saved. Try again.',
};

/// The person's own picture, with the menu behind it: their status, and signing out.
class OwnMenu extends StatelessWidget {
  const OwnMenu({
    super.key,
    required this.session,
    required this.onSignOut,
    this.isPhone = false,
  });

  final Session session;
  final VoidCallback onSignOut;
  final bool isPhone;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([session, session.liveStatus]),
    builder: (context, _) {
      final account = session.account;
      final shows = session.showsStatuses;
      // The sheet is outside this widget, so it has to follow the mode itself.
      final streamer = StreamerScope.maybeOf(context);
      Widget button(VoidCallback open) => IconButton(
        tooltip: 'You',
        onPressed: open,
        icon: WithStatusSign(
          availability: shows
              ? account.status.availability
              : Availability.online,
          size: 28,
          back: context.palette.bar,
          child: PersonPicture(
            id: account.id,
            name: account.displayName,
            size: 28,
          ),
        ),
      );
      if (shows && isPhone) {
        return button(
          () => showModalBottomSheet<void>(
            context: context,
            backgroundColor: context.palette.panel,
            isScrollControlled: true,
            useSafeArea: true,
            builder: (sheet) => SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                8,
                16,
                8,
                8 + MediaQuery.paddingOf(sheet).bottom,
              ),
              child: ListenableBuilder(
                listenable: Listenable.merge([
                  session,
                  session.liveStatus,
                  streamer,
                ]),
                builder: (_, _) => Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: _rows(context, () => Navigator.pop(sheet)),
                ),
              ),
            ),
          ),
        );
      }
      return MenuAnchor(
        menuChildren: _rows(context, () {}),
        builder: (context, menu, _) =>
            button(() => menu.isOpen ? menu.close() : menu.open()),
      );
    },
  );

  /// [context] outlives the menu. [close] puts it away, where choosing something does not.
  List<Widget> _rows(BuildContext context, VoidCallback close) {
    final account = session.account;
    final palette = context.palette;
    final muted = TextStyle(fontSize: 13, color: palette.muted);
    final where = StreamerScope.hidesDetails(context)
        ? 'Streamer mode hides the rest'
        : '${account.username} on ${session.address}';
    final signOut = MenuRow(
      icon: Icons.logout,
      text: 'Sign out',
      overflowAxis: Axis.vertical,
      onPressed: () {
        close();
        onSignOut();
      },
    );
    if (!session.showsStatuses) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Text('${account.displayName}\n$where'),
        ),
        const MenuLine(),
        signOut,
      ];
    }
    final status = account.status;
    final isConnected = session.liveStatus.value.isConnected;
    Future<void> save(Future<void> Function() how) async {
      final messenger = ScaffoldMessenger.of(context);
      try {
        await how();
      } on ApiException catch (error) {
        messenger
          ..clearSnackBars()
          ..showSnackBar(SnackBar(content: Text(statusProblem(error))));
      }
    }

    Widget choice(Availability one, String about) {
      final isChosen = status.availability == one;
      return Semantics(
        inMutuallyExclusiveGroup: true,
        checked: isChosen,
        child: MenuItemButton(
          overflowAxis: Axis.vertical,
          leadingIcon: Icon(
            availabilityIcon(one),
            color: !isConnected
                ? null
                : switch (one) {
                    Availability.online => null,
                    Availability.away => palette.warning,
                    Availability.doNotDisturb => palette.danger,
                  },
          ),
          trailingIcon: isChosen ? const Icon(Icons.check) : null,
          onPressed: isConnected
              ? () {
                  close();
                  unawaited(save(() => session.setAvailability(one)));
                }
              : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(one.title),
                Text(
                  about,
                  style: isConnected ? muted : const TextStyle(fontSize: 13),
                ),
              ],
            ),
          ),
        ),
      );
    }

    void write() {
      close();
      unawaited(showStatusWindow(context, session, isPhone: isPhone));
    }

    return menuGroups([
      [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            spacing: 12,
            children: [
              PersonPicture(
                id: account.id,
                name: account.displayName,
                size: 36,
              ),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      account.displayName,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(where, style: muted),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
      [
        if (!isConnected)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Text('You are offline', style: muted),
          ),
        choice(Availability.online, 'Notifications as usual'),
        choice(Availability.away, 'Until you change it'),
        choice(Availability.doNotDisturb, 'No notifications on any device'),
      ],
      [
        if (status.line.isEmpty)
          MenuRow(
            icon: Icons.sentiment_satisfied_outlined,
            text: 'Write a status…',
            overflowAxis: Axis.vertical,
            onPressed: isConnected ? write : null,
          )
        else
          Row(
            children: [
              Expanded(
                child: MenuItemButton(
                  overflowAxis: Axis.vertical,
                  leadingIcon: const Icon(Icons.sentiment_satisfied_outlined),
                  onPressed: isConnected ? write : null,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: isPhone ? double.infinity : 200,
                    ),
                    child: Text(
                      StreamerScope.safeText(context, status.line),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Remove your words',
                iconSize: 18,
                onPressed: isConnected
                    ? () => save(
                        () => session.setStatus(
                          PersonStatus(availability: status.availability),
                        ),
                      )
                    : null,
                icon: const Icon(Icons.close),
              ),
            ],
          ),
      ],
      [signOut],
    ]);
  }
}
