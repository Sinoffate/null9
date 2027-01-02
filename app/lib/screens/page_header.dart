import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import '../theme/reading.dart';
import 'channel_list.dart' show ActionMenu;
import 'menu_parts.dart';

/// The title of what takes the place of the messages, with what can be done there.
class PageHeader extends StatelessWidget {
  const PageHeader({
    super.key,
    required this.title,
    required this.detail,
    this.leading,
    this.menu = const [],
    this.beside,
    this.sign,
    this.inset,
    this.onBack,
    this.actions = const [],
    this.onClose,
    this.closeTooltip = 'Close thread',
  });

  final String title;
  final String detail;

  /// Behind a right click or a long press on the [title].
  final List<MenuAction> menu;

  /// In front of the title, such as a picture.
  final Widget? leading;

  /// In place of [detail], where that is more than words.
  final Widget? beside;

  /// Stands beside the buttons, or under the title where there is little room.
  final Widget? sign;

  /// Lines the title up with the messages below it.
  /// Null for the usual one.
  final double? inset;
  final VoidCallback? onBack;
  final List<Widget> actions;
  final VoidCallback? onClose;
  final String closeTooltip;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    // Turned around in the command line, so that nobody takes it for a message.
    if (!palette.hasLines) return _bar(context, detailColour: palette.muted);
    return ColoredBox(
      color: palette.text,
      child: DefaultTextStyle.merge(
        style: TextStyle(color: palette.main),
        child: IconButtonTheme(
          data: IconButtonThemeData(
            style: IconButton.styleFrom(foregroundColor: palette.main),
          ),
          child: _bar(context, detailColour: palette.main),
        ),
      ),
    );
  }

  Widget _bar(BuildContext context, {required Color detailColour}) => Container(
    constraints: BoxConstraints(minHeight: context.palette.headerHeight),
    padding: EdgeInsets.fromLTRB(
      onBack == null ? inset ?? context.palette.inset : 8,
      2,
      12,
      2,
    ),
    child: sign == null
        ? _row(context, detailColour, isWide: false)
        : LayoutBuilder(
            builder: (context, box) => _row(
              context,
              detailColour,
              isWide: box.maxWidth / ReadingScope.room(context) >= 600,
            ),
          ),
  );

  Widget _row(
    BuildContext context,
    Color detailColour, {
    required bool isWide,
  }) => Row(
    children: [
      if (onBack case final onBack?)
        IconButton(
          tooltip: 'Back',
          onPressed: onBack,
          icon: const Icon(Icons.arrow_back),
        ),
      if (leading case final leading?) ...[leading, const SizedBox(width: 10)],
      Expanded(
        child: Wrap(
          spacing: 14,
          // What stands beside the title can be as high as a finger needs.
          crossAxisAlignment: beside == null
              ? WrapCrossAlignment.end
              : WrapCrossAlignment.center,
          children: [
            Semantics(
              header: true,
              child: ActionMenu(
                title: title,
                actions: [menu],
                builder: (context) => Text(
                  title,
                  style: context.palette.heading(context.palette.titleSize),
                ),
              ),
            ),
            ?beside,
            if (detail.isNotEmpty)
              Text(detail, style: TextStyle(fontSize: 15, color: detailColour)),
            if (!isWide) ?sign,
          ],
        ),
      ),
      if (isWide)
        if (sign case final sign?)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: sign,
          ),
      ...actions,
      if (onClose case final onClose?)
        IconButton(
          tooltip: closeTooltip,
          onPressed: onClose,
          icon: const Icon(Icons.close),
        ),
    ],
  );
}
