import 'package:material_ui/material_ui.dart';

import '../screens/channel_list.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../theme/palette.dart';
import 'lockdown.dart';
import 'navigation.dart';
import 'timeouts.dart';

/// The tools in the list of channels, in this order. Each shows only to those who may open it.
const _tools = <(IconData, ServerPlace)>[
  (Icons.flag_outlined, ReportsPlace()),
  (Icons.lock_outline, LockdownPlace()),
  (Icons.people_outline, PeoplePlace()),
  (Icons.link, InvitesPlace()),
  (Icons.history, LogPlace()),
];

extension ModerationTools on Session {
  List<(IconData, ServerPlace)> get _openTools => [
    for (final tool in _tools)
      if (mayOpen(tool.$2)) tool,
  ];

  /// Whether the list of channels has this part. Most people may make invites, so that alone
  /// is not enough.
  bool get hasModeration =>
      triesNext && _openTools.any((tool) => tool.$2 is! InvitesPlace);

  String get _moderationChoice => 'moderation_open_$serverId';

  /// Whether the part is open. It is closed until someone opens it, and the device remembers it.
  bool isModerationOpen(Settings settings) =>
      hasModeration && settings.choice<bool>(_moderationChoice) == true;
}

/// The part "Moderation" of the list of channels.
class ModerationPart extends StatelessWidget {
  const ModerationPart({
    super.key,
    required this.session,
    required this.settings,
    required this.open,
    required this.onOpen,
  });

  final Session session;
  final Settings settings;

  /// The page that is on screen.
  final ServerPlace? open;
  final void Function(ServerPlace place) onOpen;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final serverId = session.serverId!;
    if (session.mayOpen(const ReportsPlace())) session.reports.follow(serverId);
    return ListenableBuilder(
      listenable: Listenable.merge([settings, session.reports]),
      builder: (context, _) {
        final isOpen = session.isModerationOpen(settings);
        final count = session.mayOpen(const ReportsPlace())
            ? session.reports.newOn(serverId)
            : 0;
        final until = switch (session.lockdown) {
          final lockdown? when session.mayLockDown => endText(
            context,
            lockdown.until,
          ),
          _ => null,
        };
        final isTouch = Theme.of(context).platform == TargetPlatform.android;
        void toggle() =>
            settings.setChoice(session._moderationChoice, isOpen ? null : true);
        final counted = count == 1 ? '1 new report' : '$count new reports';
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              button: true,
              expanded: isOpen,
              label: [
                'Moderation',
                if (until != null) 'Lockdown until $until',
                if (count > 0) counted,
              ].join(', '),
              excludeSemantics: true,
              onTap: toggle,
              child: Padding(
                padding: EdgeInsets.only(top: palette.headingTop / 2),
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    borderRadius: palette.corners,
                    onTap: toggle,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: isTouch ? 48 : palette.rowHeight,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Row(
                          spacing: 8,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Moderation',
                                    style: TextStyle(
                                      fontSize: 14,
                                      color: palette.listMuted,
                                    ),
                                  ),
                                  if (!isOpen && until != null)
                                    Text(
                                      'Lockdown until $until',
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: palette.listText,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            if (!isOpen && count > 0) CountBadge(count),
                            Icon(
                              isOpen ? Icons.expand_less : Icons.expand_more,
                              size: 20,
                              color: palette.listMuted,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (isOpen) ...[
              for (final (icon, place) in session._openTools)
                _row(
                  context,
                  icon,
                  // Another "People" can be close by, for who is here.
                  place is PeoplePlace
                      ? 'Manage people'
                      : session.titleOf(place),
                  count: place is ReportsPlace ? count : 0,
                  counted: counted,
                  note: place is LockdownPlace && until != null
                      ? 'Until $until'
                      : null,
                  isSelected: open.runtimeType == place.runtimeType,
                  onTap: () => onOpen(place),
                ),
            ],
          ],
        );
      },
    );
  }

  Widget _row(
    BuildContext context,
    IconData icon,
    String title, {
    int count = 0,
    String counted = '',
    String? note,
    bool isSelected = false,
    required VoidCallback onTap,
  }) {
    final palette = context.palette;
    final stands = isSelected || count > 0 || note != null;
    return ListButton(
      icon: icon,
      text: title,
      label: [title, ?note, if (count > 0) counted].join(', '),
      isBold: stands,
      isSelected: isSelected,
      colour: stands ? palette.listText : palette.listMuted,
      sign: note == null
          ? null
          : Text(note, style: TextStyle(fontSize: 13, color: palette.listText)),
      trailing: count > 0 ? CountBadge(count) : null,
      onTap: onTap,
    );
  }
}
