import 'package:material_ui/material_ui.dart';

import '../permissions/parts.dart' show Muted;
import '../profiles/person_picture.dart';
import '../theme/palette.dart';
import 'models.dart';

/// One thing to know, with a sign before it.
class Fact extends StatelessWidget {
  const Fact(this.icon, this.text, {super.key, this.detail, this.strong});

  final IconData icon;

  /// The most important part, in front of [text].
  final String? strong;
  final String text;
  final String? detail;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        Icon(icon, size: 20, color: context.palette.muted),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              Text.rich(
                TextSpan(
                  children: [
                    if (strong case final strong?)
                      TextSpan(
                        text: '$strong ',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    TextSpan(text: text),
                  ],
                ),
                style: const TextStyle(fontSize: 16),
              ),
              if (detail case final detail?) Muted(detail),
            ],
          ),
        ),
      ],
    ),
  );
}

/// Several [Fact]s that belong together.
class Facts extends StatelessWidget {
  const Facts(this.children, {super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: context.palette.panel,
      borderRadius: context.palette.corners,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: children,
    ),
  );
}

/// Someone with their picture, and what they are here.
class PersonLine extends StatelessWidget {
  const PersonLine(this.person, {super.key, required this.detail});

  final StandInPerson person;
  final String detail;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Row(
      spacing: 12,
      children: [
        PersonPicture(id: person.id, name: person.displayName),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                person.displayName,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Muted(detail),
            ],
          ),
        ),
      ],
    ),
  );
}
