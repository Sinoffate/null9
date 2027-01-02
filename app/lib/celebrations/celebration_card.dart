import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../profiles/person_name.dart';
import '../profiles/person_picture.dart';
import '../permissions/ranks.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import '../theme/reading.dart';
import 'celebration.dart';
import 'celebration_words.dart';
import 'falling_paper.dart';
import 'own_days.dart' show celebrationIcon;

/// Whose days the server celebrates in [message], with paper beside the words.
class CelebrationCard extends StatelessWidget {
  const CelebrationCard({
    super.key,
    required this.session,
    required this.message,
    required this.about,
    this.falls = false,
  });

  final Session session;
  final Message message;
  final Celebration about;

  /// Whether the paper falls when someone first sees it. Otherwise it only lies there.
  final bool falls;

  static const _paperWidth = 76.0;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final serverId = session.serverOfChannel(message.channelId);
    final fallen = session.fallenPaper;
    return Container(
      constraints: const BoxConstraints(maxWidth: 520),
      decoration: BoxDecoration(
        border: Border.all(color: palette.line),
        borderRadius: palette.corners,
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          // Large words on a small phone need the room more.
          final hasPaper = box.maxWidth >= ReadingScope.room(context, 260);
          return Stack(
            children: [
              if (hasPaper)
                Positioned(
                  top: 0,
                  bottom: 0,
                  right: 8,
                  width: _paperWidth,
                  child: FallingPaper(
                    isNew:
                        falls &&
                        serverId != null &&
                        fallen.isNew(serverId, message.seq),
                    onSeen: () => fallen.fell(serverId!, message.seq),
                  ),
                ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  14,
                  12,
                  hasPaper ? _paperWidth + 16 : 14,
                  14,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 12,
                  children: [
                    Row(
                      spacing: 8,
                      children: [
                        Icon(celebrationIcon, size: 16, color: palette.muted),
                        Expanded(
                          child: Text(
                            celebrationTitle(about),
                            style: TextStyle(
                              fontSize: 14,
                              color: palette.muted,
                            ),
                          ),
                        ),
                      ],
                    ),
                    for (final person in about.people)
                      _Person(
                        session: session,
                        person: person,
                        why: whyCelebrated(person, message.authorName),
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Person extends StatelessWidget {
  const _Person({
    required this.session,
    required this.person,
    required this.why,
  });

  final Session session;
  final CelebratedPerson person;
  final String why;

  @override
  Widget build(BuildContext context) => Row(
    spacing: 12,
    children: [
      SelectionContainer.disabled(
        child: PersonPicture(
          id: person.userId,
          name: person.name,
          size: 40,
          opensProfile: true,
          takesFocus: false,
        ),
      ),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PersonName(
              person.name,
              id: person.userId,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              roleColour: context.palette.roleOnMain(
                session.colourRoleOf(person.userId)?.color,
              ),
            ),
            Text(
              StreamerScope.safeText(context, why),
              style: const TextStyle(fontSize: 16)
                  .merge(ReadingScope.messageStyle(context)),
            ),
          ],
        ),
      ),
    ],
  );
}
