import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';

const brokenIcon = Icons.warning_amber_rounded;
const timelineIcon = Icons.history;
const leadingIcon = Icons.people_outline;

/// The name of a field, above it. A screen reader gets it with the field.
class FieldLabel extends StatelessWidget {
  const FieldLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 14, bottom: 6),
    child: ExcludeSemantics(
      child: Text(text, style: const TextStyle(fontSize: 15)),
    ),
  );
}

/// Something that the person should know before they go on, with what they can do.
class StateCard extends StatelessWidget {
  const StateCard({
    super.key,
    required this.icon,
    required this.title,
    required this.text,
    this.actions = const [],
    this.picture,
    this.trailing,
    this.isLive = false,
  });

  final IconData icon;

  /// In place of [icon].
  final Widget? picture;
  final String title;
  final String? text;
  final List<Widget> actions;

  /// A small button beside the text.
  final Widget? trailing;

  /// Whether a screen reader says it as soon as it is there.
  final bool isLive;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      container: true,
      liveRegion: isLive,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: palette.panel,
          borderRadius: palette.corners,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            picture ?? Icon(icon, size: 22),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  Text(
                    title,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  if (text case final text?)
                    Text(text, style: TextStyle(color: palette.muted)),
                  if (actions.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: actions,
                      ),
                    ),
                ],
              ),
            ),
            ?trailing,
          ],
        ),
      ),
    );
  }
}
