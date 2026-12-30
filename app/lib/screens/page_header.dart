import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';

/// The title of what takes the place of the messages, with what can be done there.
class PageHeader extends StatelessWidget {
  const PageHeader({
    super.key,
    required this.title,
    required this.detail,
    this.leading,
    this.beside,
    this.inset,
    this.onBack,
    this.actions = const [],
    this.onClose,
    this.closeTooltip = 'Close thread',
  });

  final String title;
  final String detail;

  /// In front of the title, such as a picture.
  final Widget? leading;

  /// In place of [detail], where that is more than words.
  final Widget? beside;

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
    child: Row(
      children: [
        if (onBack case final onBack?)
          IconButton(
            tooltip: 'Back',
            onPressed: onBack,
            icon: const Icon(Icons.arrow_back),
          ),
        if (leading case final leading?) ...[
          leading,
          const SizedBox(width: 10),
        ],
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
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: context.palette.titleSize,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              ?beside,
              if (detail.isNotEmpty)
                Text(
                  detail,
                  style: TextStyle(fontSize: 15, color: detailColour),
                ),
            ],
          ),
        ),
        ...actions,
        if (onClose case final onClose?)
          IconButton(
            tooltip: closeTooltip,
            onPressed: onClose,
            icon: const Icon(Icons.close),
          ),
      ],
    ),
  );
}
