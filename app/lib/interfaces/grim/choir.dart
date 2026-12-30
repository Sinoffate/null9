import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../api/models.dart';
import '../../call/call_service.dart';
import '../../screens/caller_menu.dart';
import '../../screens/parts.dart';
import '../../screens/person_in_call.dart';
import '../../state/call_volumes.dart';
import '../../theme/palette.dart';
import 'drawings.dart';
import 'grim_colours.dart';
import 'overflowing.dart';
import 'parts.dart';
import 'still.dart';

/// The others in the call, each in a niche with a crank for how loud they are.
class Choir extends StatefulWidget {
  const Choir({super.key});

  @override
  State<Choir> createState() => _ChoirState();
}

class _ChoirState extends State<Choir> {
  /// Nobody changes places while the mouse is over them, so that nobody turns the wrong crank.
  bool _isTouched = false;
  List<String> _order = const [];

  static const _narrowest = 84.0, _gap = 8.0;

  /// What the words and the crank below a picture take.
  static const _below = 84.0;

  /// How many stand beside each other, and how high their pictures are, so that these are as
  /// large as they can be.
  static (int across, double height) _bestFor(int people, Size room) {
    final most = max(1, (room.width + _gap) ~/ (_narrowest + _gap));
    var best = (min(most, people), 0.0);
    for (var across = 1; across <= min(most, people); across++) {
      final width = (room.width - _gap * (across - 1)) / across;
      final down = (people / across).ceil();
      final height = min(
        (room.height - _gap * (down - 1)) / down - _below,
        min(width * 1.1, 220.0),
      );
      if (height >= best.$2) best = (across, height);
    }
    // Too many for the room, which then scrolls.
    return best.$2 >= 80 ? best : (min(most, people), 92);
  }

  /// The ones who talk come first when not all have room.
  List<CallPerson> _sorted(List<CallPerson> people, int room) {
    final byId = {for (final person in people) person.id: person};
    if (!_isTouched) {
      bool talks(CallPerson one) => one.isTalking && !one.isMuted;
      _order = [
        if (people.length > room)
          for (final person in people)
            if (talks(person)) person.id,
        for (final person in people)
          if (people.length <= room || !talks(person)) person.id,
      ];
    }
    return [for (final id in _order) ?byId.remove(id), ...byId.values];
  }

  Widget _people(BuildContext context, Channel channel, CallState state) {
    final others = [
      for (final person in state.people)
        if (!person.isMe) person,
    ];
    if (others.isEmpty) {
      return Center(
        child: Text(
          state.phase == CallPhase.inCall
              ? 'The niches stand empty. Only you and the ping remain.'
              : 'The choir is still climbing the stairs.',
          textAlign: TextAlign.center,
          style: GrimFonts.titleStyle(27, color: GrimColours.bone),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, box) {
        final (across, height) = _bestFor(others.length, box.biggest);
        final width = min(
          (box.maxWidth - _gap * (across - 1)) / across,
          height * 1.2 + 10,
        );
        return MouseRegion(
          onEnter: (_) => _isTouched = true,
          onExit: (_) => setState(() => _isTouched = false),
          child: Overflowing(
            count: others.length,
            across: across,
            gap: _gap,
            builder: (controller) => SingleChildScrollView(
              controller: controller,
              child: Wrap(
                alignment: WrapAlignment.center,
                spacing: _gap,
                runSpacing: _gap,
                children: [
                  for (final person in _sorted(others, across))
                    SizedBox(
                      key: ValueKey(person.id),
                      width: width,
                      child: _Niche(
                        person: person,
                        channel: channel,
                        state: state,
                        height: height,
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final host = GrimScope.of(context).host;
    final session = host.session;
    return GrimPanel(
      colour: const Color(0xFF121816),
      label: 'Choir of the still connected',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          const Padding(
            padding: EdgeInsets.only(left: 12),
            child: PlateTitle('Choir of the still connected'),
          ),
          Expanded(
            child: ListenableBuilder(
              listenable: Listenable.merge([
                session,
                session.calls.state,
                session.codeChecks,
                host.priority,
                host.recordings,
              ]),
              builder: (context, _) => switch (session.callChannel) {
                final channel? => _people(
                  context,
                  channel,
                  session.calls.state.value,
                ),
                null => Center(
                  child: Text(
                    'The niches stand empty. You are in no call.',
                    textAlign: TextAlign.center,
                    style: GrimFonts.titleStyle(27, color: GrimColours.bone),
                  ),
                ),
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _Niche extends StatelessWidget {
  const _Niche({
    required this.person,
    required this.channel,
    required this.state,
    required this.height,
  });

  /// Of the picture.
  final double height;
  final CallPerson person;
  final Channel channel;
  final CallState state;

  /// Behind a sign, so that the rays don't hide it.
  static final _disc = BoxDecoration(
    shape: BoxShape.circle,
    color: GrimColours.black,
    border: Border.all(color: GrimColours.brass, width: 2),
  );

  @override
  Widget build(BuildContext context) {
    final host = GrimScope.of(context).host;
    final facts = PersonInCall(
      session: host.session,
      channel: channel,
      person: person,
      state: state,
      priority: host.priority,
      recordings: host.recordings,
    );
    return CallerMenu.withButton(
      session: host.session,
      userId: person.userId,
      channel: channel,
      volumes: host.volumes,
      before: facts.deviceEntries(context),
      builder: (menu) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: height,
            child: Stack(
              fit: StackFit.expand,
              children: [
                _Monk(
                  colour: Avatar.colourOf(person.userId),
                  isTalking: facts.isTalking,
                ),
                Positioned(
                  top: 2,
                  right: 2,
                  child: DecoratedBox(decoration: _disc, child: menu),
                ),
                if (facts.isTalking)
                  Positioned(
                    left: 6,
                    bottom: 6,
                    child: Container(
                      width: 36,
                      height: 36,
                      alignment: Alignment.center,
                      decoration: _disc,
                      child: const DrawnPicture(
                        wave,
                        width: 22,
                        colour: Color(0xFFFFCF5C),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          MergeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: facts.words(context, isCentered: true),
            ),
          ),
          _Crank(
            volumes: host.volumes,
            userId: person.userId,
            name: facts.name,
          ),
        ],
      ),
    );
  }
}

/// A hooded skeleton, whose jaw moves while they talk.
class _Monk extends StatelessWidget {
  const _Monk({required this.colour, required this.isTalking});

  final Color colour;
  final bool isTalking;

  @override
  Widget build(BuildContext context) => Still(
    child: ToyBuilder(
      builder: (context, state) => Sprung(
        value: state.isOn('Big skulls') ? 1.35 : 1,
        builder: (context, size) => CustomPaint(
          painter: _MonkPainter(
            GrimScope.of(context).clock,
            colour: state.isOn('Soup') ? const Color(0xFF1D0F08) : colour,
            isTalking: isTalking,
            size: size,
          ),
        ),
      ),
    ),
  );
}

class _MonkPainter extends CustomPainter {
  _MonkPainter(
    this.clock, {
    required this.colour,
    required this.isTalking,
    required this.size,
  }) : super(repaint: isTalking ? clock : null);

  final EngineClock clock;
  final Color colour;
  final bool isTalking;
  final double size;

  @override
  void paint(Canvas canvas, Size room) {
    final arch = RRect.fromRectAndCorners(
      Offset.zero & room,
      topLeft: Radius.elliptical(room.width / 2, room.height / 2),
      topRight: Radius.elliptical(room.width / 2, room.height / 2),
    );
    canvas
      ..drawRRect(arch, Paint()..color = GrimColours.black)
      ..drawRRect(arch.deflate(3), Paint()..color = GrimColours.brass)
      ..drawRRect(
        arch.deflate(5),
        Paint()
          ..color = isTalking
              ? const Color(0xFF6A1A12)
              : const Color(0xFF120D12),
      )
      ..save()
      ..clipRRect(arch.deflate(5));
    final scale = room.height / 96;
    final centre = Offset(room.width / 2, room.height * 0.52);
    final rays = Paint()
      ..color = GrimColours.gold.withValues(alpha: isTalking ? 1 : 0.12)
      ..strokeWidth = 4 * scale;
    canvas
      ..save()
      ..translate(centre.dx, centre.dy);
    for (var ray = 0; ray < 28; ray++) {
      final way = Offset.fromDirection(ray * 0.2244);
      canvas.drawLine(way * 34 * scale, way * 56 * scale, rays);
    }
    canvas.restore();
    final wide = 74 * size * scale, high = 90 * size * scale;
    final body = Rect.fromLTWH(
      centre.dx - wide / 2,
      room.height - high + 8 * scale,
      wide,
      high,
    );
    hood.paintIn(canvas, body, Color.lerp(colour, GrimColours.black, 0.35)!);
    final open = !isTalking
        ? 0.0
        : clock.isRunning
        ? 5 + 5 * ((clock.value * 5) % 2 - 1).abs()
        : 7.0;
    jaw.paintIn(
      canvas,
      body.shift(Offset(0, open * size * scale * 0.8)),
      colour,
    );
    face.paintIn(canvas, body, colour);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MonkPainter old) =>
      old.colour != colour ||
      old.isTalking != isTalking ||
      old.size != size ||
      old.clock != clock;
}

/// How loud someone is for this person alone. The same volume as in their menu.
class _Crank extends StatefulWidget {
  const _Crank({
    required this.volumes,
    required this.userId,
    required this.name,
  });

  final CallVolumes volumes;
  final String userId;
  final String name;

  @override
  State<_Crank> createState() => _CrankState();
}

class _CrankState extends State<_Crank> {
  @override
  Widget build(BuildContext context) {
    final volume = widget.volumes.of(widget.userId);
    return Row(
      children: [
        Expanded(
          child: MergeSemantics(
            child: Semantics(
              label: 'Crank the volume of ${widget.name}, for you',
              child: SliderTheme(
                data: const SliderThemeData(
                  trackHeight: 7,
                  activeTrackColor: Color(0xFFC22A1F),
                  inactiveTrackColor: GrimColours.black,
                  thumbShape: _CogThumb(),
                  overlayColor: Color(0x44FFFFFF),
                  overlayShape: RoundSliderOverlayShape(overlayRadius: 16),
                  tickMarkShape: RoundSliderTickMarkShape(tickMarkRadius: 0),
                  padding: EdgeInsets.symmetric(vertical: 9, horizontal: 11),
                ),
                child: Slider(
                  value: volume,
                  max: CallVolumes.loudest,
                  divisions: 20,
                  semanticFormatterCallback: (value) =>
                      '${(value * 100).round()}%',
                  onChanged: (value) => setState(
                    () => widget.volumes.change(widget.userId, value),
                  ),
                  onChangeEnd: (_) => widget.volumes.keep(widget.userId),
                ),
              ),
            ),
          ),
        ),
        ExcludeSemantics(
          child: Text(
            '${(volume * 100).round()}',
            style: TextStyle(fontSize: 14, color: context.palette.muted),
          ),
        ),
      ],
    );
  }
}

/// A cog that turns on its way along the track.
class _CogThumb extends SliderComponentShape {
  const _CogThumb();

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) =>
      const Size.square(24);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) =>
      paintCog(context.canvas, center, 12, const Color(0xFFC8953C), value * 12);
}
