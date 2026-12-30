import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../recording/recording_parts.dart';
import '../../screens/caller_menu.dart';
import '../../screens/person_in_call.dart';
import '../../screens/watch_parts.dart';
import '../../screens/who_is_here.dart';
import '../interface_host.dart';
import 'game_colours.dart';
import 'game_parts.dart';
import 'game_scroll.dart';
import 'pixel_art.dart';

/// Everyone in this person's own call, or nobody while they are in none.
List<PersonInCall> partyOf(InterfaceHost host) {
  final session = host.session;
  final channel = session.callChannel;
  final state = session.calls.state.value;
  if (channel == null) return const [];
  return [
    for (final person in state.people)
      PersonInCall(
        session: session,
        channel: channel,
        person: person,
        state: state,
        priority: host.priority,
        recordings: host.recordings,
      ),
  ];
}

/// What changes [partyOf].
Listenable partyNews(InterfaceHost host) => Listenable.merge([
  host.session.calls.state,
  host.session.codeChecks,
  host.priority,
  host.recordings,
]);

/// A figure for everyone in the call, as large as there is room for. [PartyWindow] says all
/// of it in words, so the figures say nothing to a screen reader.
class PartyFigures extends StatelessWidget {
  const PartyFigures({
    super.key,
    required this.host,
    required this.beat,
    this.isPhone = false,
  });

  final InterfaceHost host;
  final ValueNotifier<int> beat;

  /// Closer together, with less room for each name. The list below has them in full.
  final bool isPhone;

  static const _largest = 9.0, _smallest = 3.0;

  /// How much larger the figures are on a very high screen.
  static double scaleFor(double height) =>
      max(1, (height / 480).floorToDouble());
  static const _artWidth = 11, _artHeight = 15;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: partyNews(host),
    builder: (context, _) => LayoutBuilder(
      builder: (context, box) {
        final party = partyOf(host);
        final me = host.session.account;
        final count = max(1, party.length);
        final text = MediaQuery.textScalerOf(context).scale(1);
        // Below the figure for the name, and above it for the sign that they talk.
        final extra = 24 * text + _TalkSign.height;
        const moreHeight = 44.0;
        (int, int) grid(double dot, double height) => (
          max(1, box.maxWidth ~/ _cellWidth(dot, text)),
          max(1, height ~/ (_artHeight * dot + extra)),
        );
        var dot = _largest * scaleFor(box.maxHeight);
        var (across, down) = grid(dot, box.maxHeight);
        while (across * down < count && dot > _smallest) {
          dot--;
          (across, down) = grid(dot, box.maxHeight);
        }
        // With large text, one line of figures can be too high even so.
        final hasMore = across * down < count;
        if (hasMore) {
          (across, down) = grid(dot, box.maxHeight - moreHeight);
        }
        if (hasMore && box.maxHeight < _artHeight * dot + extra + moreHeight) {
          // The window with the party has them all.
          return const SizedBox.shrink();
        }
        final shown = _shown(party, across * down);
        final figures = [
          if (party.isEmpty)
            _Figure(
              userId: me.id,
              name: '${me.displayName} (you)',
              dot: dot,
              beat: beat,
            )
          else
            for (final facts in shown)
              _Figure.of(
                facts,
                key: ValueKey(facts.person.id),
                host: host,
                dot: dot,
                beat: beat,
                // Their name and "(you)" have no room there.
                name: isPhone && facts.person.isMe ? 'You' : null,
              ),
        ];
        return Column(
          // On the meadow, however high the scene is.
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            Flexible(
              child: ExcludeSemantics(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var n = 0; n < figures.length; n += across)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            for (final one in figures.skip(n).take(across))
                              SizedBox(
                                width: _cellWidth(dot, text),
                                height: _artHeight * dot + extra,
                                child: one,
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (hasMore)
              SizedBox(
                height: moreHeight,
                child: Center(
                  child: FilledButton(
                    onPressed: () => showWhoIsHere(context),
                    child: Text('and ${party.length - shown.length} more'),
                  ),
                ),
              ),
          ],
        );
      },
    ),
  );

  double _cellWidth(double dot, double text) => isPhone
      ? max(_artWidth * dot + 12, 62 * text)
      : max(_artWidth * dot + 20, 92 * text);

  /// Whoever talks is among them. They keep their order, so that nobody jumps around.
  static List<PersonInCall> _shown(List<PersonInCall> party, int room) {
    if (party.length <= room) return party;
    final chosen = {
      ...[
        ...party.where((one) => one.isTalking),
        ...party.where((one) => !one.isTalking),
      ].take(room),
    };
    return [...party.where(chosen.contains)];
  }
}

class _Figure extends StatelessWidget {
  const _Figure({
    required this.userId,
    required this.name,
    required this.dot,
    required this.beat,
  }) : facts = null,
       host = null;

  _Figure.of(
    PersonInCall this.facts, {
    super.key,
    required InterfaceHost this.host,
    required this.dot,
    required this.beat,
    String? name,
  }) : userId = facts.person.userId,
       name = name ?? facts.name;

  final PersonInCall? facts;
  final InterfaceHost? host;
  final String userId;
  final String name;
  final double dot;
  final ValueNotifier<int> beat;

  @override
  Widget build(BuildContext context) {
    final facts = this.facts;
    final isTalking = facts?.isTalking ?? false;
    final hero = PixelPicture(PixelArt.hero(userId), dot: dot);
    final figure = Column(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        SizedBox(
          height: _TalkSign.height,
          child: isTalking ? const _TalkSign() : null,
        ),
        if (isTalking)
          ValueListenableBuilder(
            valueListenable: beat,
            builder: (_, count, child) => Transform.translate(
              offset: Offset(0, count.isOdd ? -dot : 0),
              child: child,
            ),
            child: hero,
          )
        else
          hero,
        const SizedBox(height: 2),
        ColoredBox(
          color: GameColours.night,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 4,
              children: [
                Flexible(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: nameText(size: 14),
                  ),
                ),
                if (facts != null) ...[
                  if (facts.isRecording)
                    const Icon(
                      recordingIcon,
                      size: 16,
                      color: GameColours.danger,
                    ),
                  if (facts.isBlocked)
                    const Icon(
                      Icons.warning_amber_rounded,
                      size: 16,
                      color: GameColours.danger,
                    ),
                  ...facts.signs(context),
                ],
              ],
            ),
          ),
        ),
      ],
    );
    if (facts == null || facts.person.isMe) return figure;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: CallerMenu(
        session: facts.session,
        userId: userId,
        channel: facts.channel,
        volumes: host!.volumes,
        before: facts.deviceEntries(context),
        opensOnTap: true,
        child: figure,
      ),
    );
  }
}

/// Stands above whoever talks. The hop alone would say nothing to those who want less
/// motion.
class _TalkSign extends StatelessWidget {
  const _TalkSign();

  static const height = 26.0;

  @override
  Widget build(BuildContext context) => Container(
    width: 38,
    margin: const EdgeInsets.only(bottom: 4),
    decoration: BoxDecoration(
      color: GameColours.frame,
      border: Border.all(color: GameColours.night, width: 2),
    ),
    child: const Icon(Icons.graphic_eq, size: 18, color: GameColours.night),
  );
}

/// Everyone in the call with all there is to say about them, and how loud they are.
class PartyWindow extends StatelessWidget {
  const PartyWindow({super.key, required this.host});

  final InterfaceHost host;

  @override
  Widget build(BuildContext context) =>
      GameWindow(child: PartyList(host: host));
}

/// What stands in a [PartyWindow].
class PartyList extends StatelessWidget {
  const PartyList({super.key, required this.host, this.isPhone = false});

  final InterfaceHost host;

  /// Then few rows fit, so whoever has a problem comes first, and this person last, whom the
  /// panel below is about. Whoever talks stays in place, or a finger would miss the menu.
  final bool isPhone;

  static List<PersonInCall> _byNeed(List<PersonInCall> party) => [
    for (final one in party)
      if (!one.person.isMe && one.isBlocked) one,
    for (final one in party)
      if (!one.person.isMe && !one.isBlocked) one,
    for (final one in party)
      if (one.person.isMe) one,
  ];

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: partyNews(host),
    builder: (context, _) {
      final party = partyOf(host);
      if (party.isEmpty) return Center(child: _alone());
      return GameScroll(
        padding: EdgeInsets.symmetric(
          horizontal: 12,
          vertical: isPhone ? 6 : 10,
        ),
        gap: isPhone ? 6 : 10,
        saysHowMany: isPhone,
        children: [
          for (final one in isPhone ? _byNeed(party) : party)
            _row(context, one),
        ],
      );
    },
  );

  Widget _alone() => Padding(
    padding: const EdgeInsets.all(14),
    child: Text(
      host.session.callChannel != null
          ? 'You are on your way.'
          : 'You travel alone. Pick Travel to join a room.',
      textAlign: TextAlign.center,
      style: gameText(color: GameColours.muted),
    ),
  );

  Widget _row(BuildContext context, PersonInCall facts) {
    final person = facts.person;
    Widget place(Widget? menu) => Row(
      spacing: 4,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ...facts.words(context),
              WatchButton(
                session: facts.session,
                channelId: facts.channel.id,
                userId: person.userId,
              ),
              if (!person.isMe) ...[
                const SizedBox(height: 4),
                // Louder than normal is said in words above.
                GameBar(
                  person.volume,
                  colour: GameColours.volumeBar,
                  height: 8,
                ),
              ],
            ],
          ),
        ),
        ?menu,
      ],
    );
    if (person.isMe) return place(null);
    return CallerMenu.withButton(
      key: ValueKey(person.id),
      session: facts.session,
      userId: person.userId,
      channel: facts.channel,
      volumes: host.volumes,
      before: facts.deviceEntries(context),
      builder: place,
    );
  }
}
