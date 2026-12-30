import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../api/models.dart';
import '../../recording/recording_parts.dart';
import '../../theme/backdrop.dart';
import '../app_interface.dart';
import '../call_dock.dart';
import '../drawing.dart';
import '../interface_host.dart';
import '../scene_channel.dart';
import '../scene_fonts.dart';
import '../scene_motion.dart';
import '../scene_pages.dart';
import '../scene_people.dart';
import '../scene_rooms.dart';
import '../scene_theme.dart';
import '../text_channels.dart';
import 'dive_drawing.dart';
import 'dive_look.dart';

final diveInterface = AppInterface(
  id: 'dive',
  name: 'Dive',
  about: 'Voice channels lie deeper and deeper. Everyone in one is a fish.',
  picture: (_) => const DivePicture(),
  build: (_, host) => SceneFonts(
    fonts: const [SceneFont.baloo2],
    child: DiveInterface(host: host),
  ),
);

/// The app as the sea: each voice channel is a layer of water, this person is a submarine,
/// and text channels are bottles with letters on the surface.
class DiveInterface extends StatefulWidget {
  const DiveInterface({super.key, required this.host});

  final InterfaceHost host;

  @override
  State<DiveInterface> createState() => _DiveInterfaceState();
}

class _DiveInterfaceState extends State<DiveInterface> {
  final _scroll = ScrollController();
  final _places = <String, Places>{};
  bool _isLetterOpen = true;

  /// The call and the place of its room in the last build, to follow the submarine.
  (String?, int)? _mine;

  InterfaceHost get host => widget.host;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Brings the submarine into view once it is somewhere else.
  void _follow(List<Channel> rooms, double band) {
    final callId = host.session.callChannel?.id;
    final now = (callId, rooms.indexWhere((room) => room.id == callId));
    if (now == _mine) return;
    final isFirst = _mine == null;
    _mine = now;
    if (now.$2 < 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final place = _scroll.position;
      final top = now.$2 * band;
      final isSeen =
          top >= place.pixels - 1 &&
          top + band <= place.pixels + place.viewportDimension + 1;
      if (!isSeen) _goTo(top - band, band, isAtOnce: isFirst);
    });
  }

  /// Scrolls to the room nearest to [offset], so that every room in view is whole.
  void _goTo(double offset, double band, {bool isAtOnce = false}) {
    final last = _scroll.position.maxScrollExtent;
    final to = ((offset / band).round() * band).clamp(0.0, last);
    if (isAtOnce || MediaQuery.disableAnimationsOf(context)) {
      _scroll.jumpTo(to);
      return;
    }
    unawaited(
      _scroll.animateTo(
        to,
        duration: const Duration(milliseconds: 700),
        curve: Curves.easeInOut,
      ),
    );
  }

  void _pick(Channel channel) {
    final isOpen = _isLetterOpen && channel.id == host.textChannel?.id;
    setState(() => _isLetterOpen = !isOpen);
    if (!isOpen) host.open(channel);
  }

  @override
  Widget build(BuildContext context) => SceneTheme(
    palette: DiveLook.hull,
    style: DiveLook.label.copyWith(fontSize: 17),
    child: ListenableBuilder(
      listenable: Listenable.merge([host.session.talking, host.recordings]),
      builder: (context, _) => LayoutBuilder(
        builder: (context, box) {
          final letter = (box.maxWidth * 0.29).clamp(320.0, 620.0);
          final channel = _isLetterOpen ? host.textChannel : null;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // A small window needs the height for the water, above all with warnings about
              // the call or large text.
              _surface(
                context,
                isLow: box.maxHeight < 600,
                isTiny: box.maxHeight < _grown(context, 420),
              ),
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ColoredBox(
                      color: DiveLook.water.last,
                      // Nobody swims behind the letter.
                      child: _sea(beside: channel == null ? 0 : letter),
                    ),
                    if (channel != null)
                      Positioned(
                        top: 0,
                        bottom: 0,
                        right: 0,
                        width: letter,
                        child: _letter(channel),
                      ),
                  ],
                ),
              ),
              CallDock(host: host, leaveWord: 'Surface', style: DiveLook.label),
            ],
          );
        },
      ),
    ),
  );

  /// The evening sky, with the bottles in front of the first waves.
  Widget _surface(
    BuildContext context, {
    required bool isLow,
    required bool isTiny,
  }) => SizedBox(
    height: _grown(
      context,
      isTiny
          ? 62
          : isLow
          ? 96
          : 146,
    ),
    child: Stack(
      fit: StackFit.expand,
      children: [
        const IgnorePointer(
          child: RepaintBoundary(child: CustomPaint(painter: DuskPainter())),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(24, isLow ? 6 : 12, 16, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 16,
            children: [
              SizedBox(
                width: 210,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // It also stands at the top of the window.
                    if (!isTiny)
                      Semantics(
                        header: true,
                        child: Text(
                          host.session.server?.name ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: DiveLook.title.copyWith(fontSize: 32),
                        ),
                      ),
                    ScenePages(
                      host: host,
                      colour: DiveLook.ink,
                      style: DiveLook.label.copyWith(fontSize: 17),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: isLow
                    ? _bottles(hasGlass: false)
                    // Deep enough for the waves to cover the lower half of the glass.
                    : Container(
                        height: _grown(context, 146) - 12 - 38,
                        alignment: Alignment.bottomRight,
                        child: _bottles(hasGlass: true),
                      ),
              ),
            ],
          ),
        ),
        const IgnorePointer(
          child: RepaintBoundary(child: CustomPaint(painter: WavesPainter())),
        ),
      ],
    ),
  );

  Widget _bottles({required bool hasGlass}) => LayoutBuilder(
    builder: (context, box) {
      final all = textChannels(host.session);
      const width = 136.0;
      final fits = max(1, box.maxWidth ~/ width);
      final hasMore = all.length > fits;
      final openId = host.textChannel?.id;
      return Row(
        crossAxisAlignment: hasGlass
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          for (final channel in firstChannels(
            all,
            hasMore ? max(1, fits - 1) : fits,
            openId,
          ))
            SizedBox(
              width: width,
              child: _BottleOf(
                channel,
                hasGlass: hasGlass,
                isOpen: _isLetterOpen && channel.id == openId,
                onTap: () => _pick(channel),
              ),
            ),
          if (hasMore)
            SizedBox(
              width: width,
              child: Padding(
                padding: EdgeInsets.only(bottom: hasGlass ? 18 : 0),
                child: AllChannels(
                  host: host,
                  onOpened: () => setState(() => _isLetterOpen = true),
                ),
              ),
            ),
        ],
      );
    },
  );

  Widget _letter(Channel channel) => Padding(
    padding: const EdgeInsets.fromLTRB(0, 14, 16, 14),
    child: SceneTheme(
      palette: DiveLook.letter,
      child: Material(
        color: DiveLook.letter.main,
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(6),
          topRight: Radius.circular(26),
          bottomRight: Radius.circular(6),
          bottomLeft: Radius.circular(26),
        ),
        clipBehavior: Clip.antiAlias,
        child: SceneChannel(
          host: host,
          channel: channel,
          onClose: () => setState(() => _isLetterOpen = false),
        ),
      ),
    ),
  );

  Widget _sea({required double beside}) => LayoutBuilder(
    builder: (context, box) {
      final rooms = host.session.voiceChannels;
      if (rooms.isEmpty) {
        return const Center(child: Text('There is no voice channel here.'));
      }
      final least = _grown(context, 152);
      final hasMore = least * rooms.length > box.maxHeight;
      // With hardly any height left, the water can still be scrolled.
      final more = hasMore && box.maxHeight > _grown(context, 100)
          ? _grown(context, 40)
          : 0.0;
      // Only whole ones, so that no button is cut in half at the edge.
      final fits = hasMore
          ? max(1, (box.maxHeight - more) ~/ least)
          : rooms.length;
      final band = max(
        hasMore && fits == 1 ? least : 0.0,
        (box.maxHeight - more) / fits,
      );
      _follow(rooms, band);
      final water = _water(rooms, band, box.maxWidth, beside);
      return Column(
        children: [
          Expanded(child: water),
          if (more > 0)
            SizedBox(
              height: more,
              child: Padding(
                padding: EdgeInsets.only(right: beside),
                child: _MoreRooms(
                  scroll: _scroll,
                  band: band,
                  rooms: rooms.length,
                  fits: fits,
                  onTurn: (by) =>
                      _goTo(_scroll.offset + by * fits * band, band),
                ),
              ),
            ),
        ],
      );
    },
  );

  Widget _water(List<Channel> rooms, double band, double width, double beside) {
    final callId = host.session.callChannel?.id;
    // The reef and the wreck stand where nobody swims.
    double? decorAt(int index) {
      if (index >= rooms.length) return null;
      final from = width - beside - SeaPainter.decor - 16;
      final swimmers = host.session.callers(rooms[index].id).length;
      return from < 250 + swimmers * (band - 12) * 1.5 ? null : from;
    }

    final sea = SeaPainter(
      bands: rooms.length,
      bandHeight: band,
      reefAt: decorAt(1),
      wreckAt: decorAt(2),
    );
    final size = Size(width, band * rooms.length);
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    // A picture of very many rooms would take more memory than it is worth.
    final isHuge =
        size.width * size.height * pixelRatio * pixelRatio > 12000000;
    return SceneMotion(
      // So that a quiet sea costs nothing.
      isLively:
          callId != null &&
          host.session
              .callers(callId)
              .keys
              .any((id) => host.session.isTalkingIn(callId, id)),
      builder: (context, time) => SingleChildScrollView(
        controller: _scroll,
        child: SizedBox(
          height: band * rooms.length,
          child: Stack(
            fit: StackFit.expand,
            children: [
              IgnorePointer(
                child: isHuge
                    ? CustomPaint(painter: sea)
                    : StillScene(
                        size: size,
                        pixelRatio: pixelRatio,
                        ground: DiveLook.water.last,
                        painter: sea,
                      ),
              ),
              Padding(
                padding: EdgeInsets.only(right: beside),
                child: Column(
                  children: [
                    for (final (index, room) in rooms.indexed)
                      SizedBox(
                        key: ValueKey(room.id),
                        height: band,
                        child: _Band(
                          host: host,
                          room: room,
                          depth: _depths[min(index, _depths.length - 1)],
                          places: _places[room.id] ??= Places(),
                          time: time,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Says that there are rooms out of sight, and leads to them.
class _MoreRooms extends StatelessWidget {
  const _MoreRooms({
    required this.scroll,
    required this.band,
    required this.rooms,
    required this.fits,
    required this.onTurn,
  });

  final ScrollController scroll;
  final double band;
  final int rooms;
  final int fits;

  /// Goes one page down with 1, and one up with -1.
  final ValueChanged<int> onTurn;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: scroll,
    builder: (context, _) {
      final at = scroll.hasClients && scroll.position.hasPixels
          ? scroll.offset / band
          : 0.0;
      final above = (at - 0.05).ceil().clamp(0, max(0, rooms - fits)).toInt();
      final below = max(0, rooms - fits - (at + 0.05).floor());
      Widget turn(int by, int count, IconData icon, String where) =>
          TextButton.icon(
            style: TextButton.styleFrom(
              foregroundColor: DiveLook.ink,
              iconColor: DiveLook.yellow,
              minimumSize: const Size(48, 36),
            ),
            onPressed: () => onTurn(by),
            icon: Icon(icon, size: 20),
            label: Text(
              '$count more ${count == 1 ? 'room' : 'rooms'} $where',
              style: DiveLook.label.copyWith(fontSize: 16),
            ),
          );
      return FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          spacing: 12,
          children: [
            if (above > 0) turn(-1, above, Icons.arrow_upward, 'above'),
            if (below > 0) turn(1, below, Icons.arrow_downward, 'below'),
          ],
        ),
      );
    },
  );
}

/// Only for the picture. A screen reader leaves them out.
const _depths = [
  '10 metres',
  '40 metres, the reef',
  '120 metres, the wreck',
  '900 metres',
  '2,000 metres',
  'Very deep',
];

/// Room for words that are larger than usual.
double _grown(BuildContext context, double height) =>
    height * max(1, MediaQuery.textScalerOf(context).scale(1));

class _BottleOf extends StatelessWidget {
  const _BottleOf(
    this.channel, {
    required this.isOpen,
    required this.hasGlass,
    required this.onTap,
  });

  final Channel channel;

  /// Whether there is room for the bottle, and not only for the name on it.
  final bool hasGlass;
  final bool isOpen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isFresh = channel.unread > 0;
    final (back, ink) = isFresh
        ? (DiveLook.yellow, DiveLook.night)
        : isOpen
        ? (DiveLook.ink, DiveLook.night)
        : (DiveLook.tag, DiveLook.ink);
    return Semantics(
      button: true,
      expanded: isOpen,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: back,
                    borderRadius: BorderRadius.circular(14),
                    border: isOpen
                        ? Border.all(color: DiveLook.ink, width: 2)
                        : null,
                  ),
                  child: ChannelName(
                    channel,
                    style: DiveLook.label.copyWith(fontSize: 17, color: ink),
                  ),
                ),
                if (hasGlass) Bottle(isFresh: isFresh),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A voice channel: its name and button, and everyone in it.
class _Band extends StatelessWidget {
  const _Band({
    required this.host,
    required this.room,
    required this.depth,
    required this.places,
    required this.time,
  });

  final InterfaceHost host;
  final Channel room;
  final String depth;
  final Places places;
  final ValueNotifier<double> time;

  @override
  Widget build(BuildContext context) {
    final callers = sceneCallers(host, room);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 12, 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          SizedBox(width: 214, child: _about(callers)),
          Expanded(child: _swimmers(callers)),
        ],
      ),
    );
  }

  Widget _about(List<SceneCaller> callers) {
    final recorders = recordersInWords(host, room, callers);
    final door = RoomDoor.of(host, room);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Tooltip(
          message: room.name,
          excludeFromSemantics: true,
          child: Text(
            room.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: DiveLook.title.copyWith(fontSize: 25),
          ),
        ),
        Text(countInWords(host, room)),
        if (recorders != null)
          Tooltip(
            message: recorders,
            excludeFromSemantics: true,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 5,
              children: [
                const Icon(recordingIcon, size: 17, color: DiveLook.yellow),
                Expanded(
                  child: Text(
                    recorders,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: DiveLook.label.copyWith(fontSize: 15),
                  ),
                ),
              ],
            ),
          )
        else
          ExcludeSemantics(child: Text(depth, maxLines: 1)),
        const SizedBox(height: 6),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: door == RoomDoor.canJoin
                ? DiveLook.yellow
                : DiveLook.night,
            foregroundColor: door == RoomDoor.canJoin
                ? DiveLook.night
                : DiveLook.ink,
            disabledBackgroundColor: DiveLook.night,
            disabledForegroundColor: DiveLook.ink,
            minimumSize: const Size(48, 40),
            padding: const EdgeInsets.symmetric(horizontal: 18),
            shape: const StadiumBorder(),
          ),
          onPressed: door.actionOn(host, room),
          child: Text(
            switch (door) {
              RoomDoor.joining => 'Diving…',
              RoomDoor.inside => 'You are here',
              RoomDoor.canJoin => 'Dive in',
              RoomDoor.shut => 'Look',
            },
            semanticsLabel: door.spoken(room),
            style: DiveLook.label.copyWith(
              fontSize: 17,
              color: door == RoomDoor.canJoin ? DiveLook.night : DiveLook.ink,
            ),
          ),
        ),
      ],
    );
  }

  Widget _swimmers(List<SceneCaller> all) => LayoutBuilder(
    builder: (context, box) {
      const least = 104.0;
      final fits = max(1, box.maxWidth ~/ least);
      final hasMore = all.length > fits;
      final shown = places.pick(all, hasMore ? max(1, fits - 1) : fits);
      final colours = coloursOf([
        for (final caller in all) caller.id,
      ], DiveLook.fish.length);
      final width = (box.maxWidth / (shown.length + (hasMore ? 1 : 0))).clamp(
        least,
        box.maxHeight * 1.5,
      );
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final caller in shown)
            Container(
              key: ValueKey(caller.id),
              width: width,
              // Not all at one height, but each always at the same.
              padding: EdgeInsets.only(
                top: steadyNumber(caller.id) % 3 * box.maxHeight * 0.06,
              ),
              child: CallerFigure(
                host: host,
                caller: caller,
                child: _Swimmer(
                  caller,
                  colour: colours[caller.id]!,
                  time: time,
                  height: (box.maxHeight * 0.55).clamp(76.0, 130.0),
                ),
              ),
            ),
          if (hasMore)
            SizedBox(
              width: width,
              height: box.maxHeight,
              child: Center(
                child: TextButton(
                  style: TextButton.styleFrom(foregroundColor: DiveLook.ink),
                  onPressed: () => host.open(room),
                  child: Text(
                    'and ${all.length - shown.length} more',
                    textAlign: TextAlign.center,
                    style: DiveLook.label.copyWith(fontSize: 17),
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}

class _Swimmer extends StatelessWidget {
  const _Swimmer(
    this.caller, {
    required this.colour,
    required this.time,
    required this.height,
  });

  final SceneCaller caller;
  final ValueNotifier<double> time;

  final double height;

  /// The place of the colour in [DiveLook.fish].
  final int colour;

  @override
  Widget build(BuildContext context) {
    final body = caller.isMe
        ? Submarine(scale: height / Submarine.size.height)
        : Fish(
            userId: caller.id,
            colour: colour,
            scale: height / Fish.size.height,
          );
    final start = steadyNumber(caller.id) % 7;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: height,
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              ExcludeSemantics(
                child: FittedBox(
                  child: caller.isInMyCall
                      ? Drifting(
                          time: time,
                          offset: (time) => Offset(
                            (caller.isMe ? 3 : 8) * (sin(time * 1.1 + start)),
                            3 * sin(time * 0.8 + start),
                          ),
                          child: body,
                        )
                      : body,
                ),
              ),
              Positioned(bottom: 0, child: CallerSigns(caller)),
              if (caller.isTalking)
                const Positioned(
                  top: 0,
                  left: 0,
                  child: TalkingSign(
                    colour: DiveLook.yellow,
                    ink: DiveLook.night,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 2),
        Text(
          caller.isMe ? 'You' : caller.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: DiveLook.label.copyWith(fontSize: 17),
        ),
      ],
    );
  }
}

/// The dive in small, for the settings.
class DivePicture extends StatelessWidget {
  const DivePicture({super.key});

  static final _shapes = [
    Shape.fill('M0 0H200V30H0Z', DiveLook.duskTop, fade: DiveLook.duskLow),
    for (var n = 0; n < 4; n++)
      Shape.fill(
        'M0 ${26 + n * 22}Q25 ${22 + n * 22} 50 ${26 + n * 22}'
        'T100 ${26 + n * 22}T150 ${26 + n * 22}T200 ${26 + n * 22}V110H0Z',
        DiveLook.water[n],
      ),
    Shape.fill('M62 16H78V22H62Z', DiveLook.freshGlass),
    Shape.fill('M104 14H120V20H104Z', DiveLook.oldGlass),
    Shape.fill(
      'M30 62H56A9 9 0 0 1 56 80H30A9 9 0 0 1 30 62Z',
      DiveLook.yellow,
    ),
    Shape.fill('M36 54H46V62H36Z', DiveLook.brass),
    Shape.circle(32, 71, 4, DiveLook.night),
    for (final (x, y, colour) in const [
      (96.0, 44.0, Color(0xFFFF9B7D)),
      (92.0, 72.0, Color(0xFF9CC4FF)),
      (128.0, 92.0, Color(0xFFCBE07A)),
    ]) ...[
      Shape.fill(
        'M$x ${y}Q${x + 8} ${y - 9} ${x + 20} ${y}L${x + 27} ${y - 6}V${y + 6}'
        'L${x + 20} ${y}Q${x + 8} ${y + 9} $x ${y}Z',
        colour,
      ),
      Shape.circle(x + 6, y - 1, 1.6, DiveLook.night),
    ],
    Shape.fill(
      'M150 36H192V98Q192 102 188 102H154Q150 102 150 98Z',
      const Color(0xFFFFF3D6),
    ),
    Shape.line('M157 48H184M157 58H178M157 68H182', const Color(0xFF8A7A5A), 3),
  ];

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.cover,
    child: Drawing(_shapes, size: const Size(200, 110)),
  );
}
