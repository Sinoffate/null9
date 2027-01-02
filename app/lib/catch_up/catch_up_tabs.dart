import 'package:material_ui/material_ui.dart';

import '../screens/page_tab.dart';
import '../theme/palette.dart';

/// The page "Catch up": what was meant for the person, and their own tasks behind a tab.
class CatchUpTabs extends StatelessWidget {
  const CatchUpTabs({
    super.key,
    required this.isOnTasks,
    required this.onTasks,
    required this.child,
  });

  final bool isOnTasks;

  /// Goes to the tasks, or back.
  final ValueChanged<bool> onTasks;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: EdgeInsets.symmetric(horizontal: context.palette.inset),
        child: Wrap(
          spacing: 4,
          children: [
            PageTab(
              text: 'For you',
              isOpen: !isOnTasks,
              onTap: () => onTasks(false),
            ),
            PageTab(
              text: 'Your tasks',
              isOpen: isOnTasks,
              onTap: () => onTasks(true),
            ),
          ],
        ),
      ),
      Expanded(child: child),
    ],
  );
}
