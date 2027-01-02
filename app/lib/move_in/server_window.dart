import 'package:material_ui/material_ui.dart';

import '../screens/call_places.dart';
import '../screens/parts.dart';
import '../theme/palette.dart';

/// Opens [page] in a window of its own, or over the whole screen on a phone, with the call
/// below it. [page] fills it, or with [fits] makes it as high as it needs.
Future<void> showServerWindow(
  BuildContext context,
  Widget page, {
  double maxWidth = 820,
  double maxHeight = 760,
  bool fits = false,

  /// Takes the place of the window that is open.
  bool replaces = false,
}) => showCallWindow<void>(
  context,
  Builder(
    builder: (context) {
      final MediaQueryData(:size, :viewInsets) = MediaQuery.of(context);
      final isPhone = size.width < phoneWidth;
      final withCall = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            fit: fits && !isPhone ? FlexFit.loose : FlexFit.tight,
            child: page,
          ),
          CallBarBelow(
            isTyping: viewInsets.bottom > 0,
            isLow: size.height < 500,
          ),
        ],
      );
      if (isPhone) {
        return Dialog.fullscreen(
          backgroundColor: context.palette.main,
          child: SafeArea(child: withCall),
        );
      }
      return Dialog(
        backgroundColor: context.palette.main,
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth, maxHeight: maxHeight),
          child: withCall,
        ),
      );
    },
  ),
  replaces: replaces,
  // A tap beside it would throw away what was ticked.
  closesBeside: false,
);

/// One step in such a window: what it is about, and the buttons below.
class ServerWindowPage extends StatelessWidget {
  const ServerWindowPage({
    super.key,
    required this.title,
    required this.body,
    required this.buttons,
    this.besideButtons,
    this.problem,
    this.fits = false,
  });

  final String title;
  final Widget body;
  final List<Widget> buttons;
  final String? besideButtons;
  final String? problem;

  /// Whether the window is only as high as this needs. Say the same to [showServerWindow].
  final bool fits;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      PageHeading(title, key: ValueKey(title), size: 26, takesFocus: true),
      const SizedBox(height: 12),
      Flexible(
        fit: fits && MediaQuery.sizeOf(context).width >= phoneWidth
            ? FlexFit.loose
            : FlexFit.tight,
        child: body,
      ),
      if (problem case final problem?) ...[
        const SizedBox(height: 12),
        Note(text: problem, isError: true),
      ],
      const SizedBox(height: 12),
      OverflowBar(
        alignment: besideButtons == null
            ? MainAxisAlignment.end
            : MainAxisAlignment.spaceBetween,
        spacing: 10,
        overflowSpacing: 10,
        children: [
          if (besideButtons case final text?) Text(text),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 10,
            runSpacing: 10,
            children: buttons,
          ),
        ],
      ),
    ],
  );
}
