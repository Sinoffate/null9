import 'package:material_ui/material_ui.dart';

import '../finding/find_box.dart';
import '../finding/found.dart';
import '../screens/channel_list.dart' show ListButton;
import '../theme/palette.dart';
import 'answers.dart';

/// The help as a list of settings has it: an entry below the pages, and answers among the
/// results.
class HelpInList {
  const HelpInList({
    required this.groups,
    required this.isOpen,
    required this.open,
    required this.openTour,
  });

  /// With the answers that fit this device.
  final List<(HelpGroup, List<HelpAnswer>)> groups;
  final bool isOpen;

  /// Opens an answer, or the page with all of them.
  final void Function([HelpAnswer? answer]) open;

  /// Opens the page where the tour can be seen again. Null without a server to show it on.
  final VoidCallback? openTour;

  List<Found> get found => [
    ...foundInHelp(groups, open),
    if (openTour case final openTour?)
      Found(
        'Show the tour',
        words: 'tutorial introduction guide new',
        place: groups.first.$1.title,
        isAnswer: true,
        open: openTour,
      ),
  ];

  /// The one button for when nothing fits.
  List<Widget> whereNothing(Finding finding) => [
    OutlinedButton(
      onPressed: () {
        finding.clear();
        open();
      },
      child: const Text('Open the help'),
    ),
  ];
}

/// Stays in view while the pages above it scroll.
class HelpEntry extends StatelessWidget {
  const HelpEntry(this.help, {super.key});

  final HelpInList help;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Divider(height: 1, color: palette.listMuted.withValues(alpha: 0.4)),
          ListButton(
            icon: Icons.help_outline,
            text: 'Help',
            colour: help.isOpen ? palette.listText : palette.listMuted,
            isBold: help.isOpen,
            isSelected: help.isOpen,
            onTap: help.open,
          ),
        ],
      ),
    );
  }
}
