import 'package:material_ui/material_ui.dart';

import '../../api/models.dart';
import '../../recording/recording_parts.dart';
import '../../screens/channel_list.dart' show channelSections;
import '../../theme/palette.dart';
import '../../theme/reading.dart';
import 'breakable.dart';
import 'drawings.dart';
import 'grim_colours.dart';
import 'grim_state.dart';
import 'parts.dart';
import 'still.dart';

/// Four needless steps to another voice channel, and one plain button that skips them. Only
/// the last step and that button join anything, and both do it as the normal view does.
class RiteOfPassage extends StatelessWidget {
  const RiteOfPassage({super.key});

  static const height = 262.0;

  /// With a seal that is large enough for a finger.
  static const phoneHeight = 286.0;

  @override
  Widget build(BuildContext context) {
    final GrimScope(:host, :clock) = GrimScope.of(context);
    final session = host.session;
    return GrimPanel(
      colour: const Color(0xFF1D0B0A),
      label: 'Rite of passage between rooms',
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            right: 40,
            top: -24,
            width: 80,
            height: 80,
            child: RepaintBoundary(
              child: ToyBuilder(
                builder: (context, state) => CustomPaint(
                  painter: _CogPainter(clock, isFast: state.isOn('Cogs')),
                ),
              ),
            ),
          ),
          ListenableBuilder(
            listenable: session,
            builder: (context, _) => ToyBuilder(
              builder: (context, state) {
                // In the order of the list of channels.
                final rooms = [
                  if (session.server case final server?)
                    for (final section in channelSections(session, server))
                      for (final channel in section.channels)
                        if (channel.kind == ChannelKind.voice) channel,
                ];
                final own = session.callChannel;
                final others = [
                  for (final room in rooms)
                    if (room.id != own?.id) room,
                ];
                // Points at a room that can be entered, whatever happened to the last one.
                final room =
                    others
                        .where((one) => one.id == state.destination)
                        .firstOrNull ??
                    others.firstOrNull;
                return _steps(context, room, others, own);
              },
            ),
          ),
          const RepairTape(GrimModule.rite),
        ],
      ),
    );
  }

  Widget _steps(
    BuildContext context,
    Channel? room,
    List<Channel> others,
    Channel? own,
  ) {
    final GrimScope(:host, :state) = GrimScope.of(context);
    final session = host.session;
    const title = Padding(
      padding: EdgeInsets.only(left: 12),
      child: PlateTitle('Rite of passage'),
    );
    if (room == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          title,
          Expanded(
            child: Center(
              child: Text(
                own == null
                    ? 'There is no other room. There never was.'
                    : 'You dwell in ${own.name}. There is no other room.',
                textAlign: TextAlign.center,
                style: GrimFonts.textStyle(18),
              ),
            ),
          ),
        ],
      );
    }
    final callers = session.callers(room.id);
    final inside = callers.length;
    // As in the list of channels, before anyone joins.
    final isRecorded = callers.values.any((caller) => caller.isRecording);
    final isSigned = state.isSignedFor(room.id);
    final isSealed = state.isSealedFor(room.id);
    final isReady = isSigned && isSealed;
    final mayEnter = room.may('connect') && !room.isTakenOut;

    // The normal page of the channel says why someone can't join, and by whom that is.
    Future<void> enter() async =>
        mayEnter ? await host.join(room) : host.open(room);

    final wheel = GrimTap(
      label:
          'One. Turn the wheel of fates, now at ${room.name}, $inside inside'
          '${isRecorded ? ', being recorded' : ''}',
      onTap: () {
        final next = others[(others.indexOf(room) + 1) % others.length];
        state.turnWheelTo(next.id);
      },
      child: DecoratedBox(
        decoration: sunk,
        child: Row(
          spacing: 10,
          children: [
            const SizedBox(width: 0),
            Sprung(
              value: others.indexOf(room) * 0.9,
              duration: const Duration(milliseconds: 900),
              curve: const Cubic(0.3, 2, 0.5, 1),
              builder: (context, turn) => CustomPaint(
                size: const Size.square(42),
                painter: _WheelPainter(turn),
              ),
            ),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'I. Turn the wheel',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GrimFonts.textStyle(15),
                  ),
                  Text(
                    inside == 0 ? room.name : '${room.name}, $inside inside',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GrimFonts.titleStyle(
                      23,
                      color: const Color(0xFFF7EBCA),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    final writ = GrimTap(
      label: 'Two. Sign Writ IX, leave to walk to ${room.name}',
      isOn: isSigned,
      onTap: () => state.signFor(room.id),
      child: ColoredBox(
        color: GrimColours.parchmentDark,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 3, 10, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'II. Writ IX, for ${room.name}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GrimFonts.textStyle(
                  15,
                  weight: 700,
                  color: GrimColours.ink,
                ),
              ),
              Text(
                'Sign here, in blood:',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GrimFonts.textStyle(14, color: GrimColours.ink),
              ),
              Expanded(
                child: Container(
                  width: double.infinity,
                  decoration: const BoxDecoration(
                    border: Border(
                      bottom: BorderSide(color: GrimColours.ink, width: 2),
                    ),
                  ),
                  child: FittedBox(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      isSigned ? session.account.displayName : ' ',
                      style: GrimFonts.titleStyle(
                        22,
                        weight: 900,
                        color: const Color(0xFF7C100E),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final seal = GrimTap(
      label: 'Three. Press the seal of mild regret',
      isOn: isSealed,
      onTap: () => state.sealFor(room.id),
      child: DecoratedBox(
        decoration: sunk,
        child: Row(
          spacing: 8,
          children: [
            const SizedBox(width: 0),
            Sprung(
              value: isSealed ? 1 : 0.86,
              builder: (context, size) => Transform.scale(
                scale: size,
                child: Container(
                  width: 30,
                  height: 30,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isSealed
                        ? const Color(0xFFD3372C)
                        : const Color(0xFF6B5A4A),
                  ),
                  child: const DrawnPicture(
                    skull,
                    width: 17,
                    colour: Color(0xFF3A0504),
                  ),
                ),
              ),
            ),
            Expanded(
              child: Text(
                'III. Press the seal',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GrimFonts.textStyle(15),
              ),
            ),
          ],
        ),
      ),
    );
    final femur = GrimTap(
      label: 'Four. Pull the femur to join ${room.name}',
      onTap: () async {
        if (!state.pullFor(room.id)) return;
        await enter();
      },
      child: DecoratedBox(
        decoration: sunk,
        child: Column(
          children: [
            Expanded(
              child: Sprung(
                value: isReady ? 1 : 0,
                builder: (context, down) => CustomPaint(
                  size: Size.infinite,
                  painter: _FemurPainter(down, isReady: isReady),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                'IV. Pull',
                style: GrimFonts.textStyle(16, weight: 700, height: 1),
              ),
            ),
          ],
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        title,
        const SizedBox(height: 6),
        Expanded(
          // The plain button below works all the same.
          child: Breakable(
            GrimModule.rite,
            hasTape: false,
            // The plain button has the space in text that the person chose.
            child: ReadingScope.fixed(
              child: Still(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: [
                    Expanded(
                      // The plain button below says the same in the full size of the text.
                      child: MediaQuery.withClampedTextScaling(
                        maxScaleFactor: 1.15,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 5,
                          children: [
                            SizedBox(height: 48, child: wheel),
                            Expanded(child: writ),
                            SizedBox(
                              height:
                                  Theme.of(context).platform ==
                                      TargetPlatform.android
                                  ? 48
                                  : 38,
                              child: seal,
                            ),
                          ],
                        ),
                      ),
                    ),
                    SizedBox(width: 72, child: femur),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          spacing: 8,
          children: [
            Expanded(
              child: isRecorded
                  ? RecordingMark(
                      colour: context.palette.listDanger,
                      fontSize: 15,
                    )
                  : Text(
                      [
                        if (own == null)
                          'You dwell nowhere.'
                        else
                          'You dwell in ${own.name}.',
                        if (isReady) 'The femur is ready.',
                      ].join(' '),
                      // Two lines of large text would take the room of the writ.
                      maxLines:
                          ReadingScope.room(context, 15) >
                              (ReadingScope.isRoomy(context) ? 19 : 23)
                          ? 1
                          : 2,
                      overflow: TextOverflow.ellipsis,
                      style: GrimFonts.textStyle(
                        15,
                        color: const Color(0xFFF3CF78),
                      ),
                    ),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 190),
              child: PlainButton(
                text: mayEnter ? 'Just join ${room.name}' : 'Why not to go in',
                onTap: enter,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// A button from a calmer world. It does what it says at once.
class PlainButton extends StatelessWidget {
  const PlainButton({super.key, required this.text, required this.onTap});

  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => FilledButton(
    style: FilledButton.styleFrom(
      backgroundColor: const Color(0xFFF4F4F4),
      foregroundColor: const Color(0xFF1A1A1A),
      minimumSize: const Size(48, 34),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      textStyle: TextStyle(
        fontFamily: context.palette.buttonFont,
        fontSize: 14,
      ),
    ),
    onPressed: onTap,
    child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
  );
}

class _CogPainter extends CustomPainter {
  _CogPainter(this.clock, {required this.isFast}) : super(repaint: clock);

  final EngineClock clock;
  final bool isFast;

  @override
  void paint(Canvas canvas, Size size) => paintCog(
    canvas,
    size.center(Offset.zero),
    size.width / 2,
    const Color(0xFF6A2A20),
    clock.value * (isFast ? 0.7 : 0.16),
  );

  @override
  bool shouldRepaint(_CogPainter old) =>
      old.clock != clock || old.isFast != isFast;
}

class _WheelPainter extends CustomPainter {
  const _WheelPainter(this.turn);

  final double turn;

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero);
    paintCog(canvas, centre, size.width / 2, const Color(0xFF9A7434), turn);
    canvas
      ..translate(centre.dx, centre.dy)
      ..rotate(turn)
      ..drawPath(
        Path()
          ..moveTo(0, -size.height / 2)
          ..lineTo(5, -2)
          ..lineTo(-5, -2)
          ..close(),
        Paint()..color = GrimColours.ember,
      );
  }

  @override
  bool shouldRepaint(_WheelPainter old) => old.turn != turn;
}

class _FemurPainter extends CustomPainter {
  const _FemurPainter(this.down, {required this.isReady});

  final double down;
  final bool isReady;

  @override
  void paint(Canvas canvas, Size size) {
    final slot = Rect.fromCenter(
      center: size.center(Offset.zero),
      width: 14,
      height: size.height - 16,
    );
    canvas
      ..drawRect(slot, Paint()..color = GrimColours.black)
      ..drawRect(
        slot,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = GrimColours.rust,
      );
    final long = size.height * 0.6;
    bone.paintIn(
      canvas,
      Rect.fromLTWH(
        size.width / 2 - 11,
        6 + (size.height - long - 12) * down,
        22,
        long,
      ),
      isReady ? const Color(0xFFFF9D4D) : const Color(0xFFD9CAA2),
    );
  }

  @override
  bool shouldRepaint(_FemurPainter old) =>
      old.down != down || old.isReady != isReady;
}
