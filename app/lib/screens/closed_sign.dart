import 'package:material_ui/material_ui.dart';

import '../state/closed.dart';

/// Shows with icons that someone is muted or deafened. There are none for anyone else.
/// Whoever places these also says it in words, for screen readers.
List<Widget> closedSigns(
  Closed closed, {
  required bool isMutedByModerator,
  required Color colour,
  required Color moderatorColour,
}) => [
  if (isMutedByModerator)
    ClosedSign(
      Icons.mic_off_outlined,
      'Muted by a moderator',
      colour: moderatorColour,
    )
  else if (closed != Closed.nothing)
    ClosedSign(Icons.mic_off_outlined, 'Muted', colour: colour),
  if (closed == Closed.everything)
    ClosedSign(Icons.headset_off_outlined, 'Deafened', colour: colour),
];

class ClosedSign extends StatelessWidget {
  const ClosedSign(this.icon, this.words, {super.key, required this.colour});

  final IconData icon;
  final String words;
  final Color colour;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: words,
    excludeFromSemantics: true,
    child: Icon(icon, size: 16, color: colour),
  );
}
