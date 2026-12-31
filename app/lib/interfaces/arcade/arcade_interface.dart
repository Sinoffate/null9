import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../api/models.dart';
import '../../call/watching.dart' show WatchPhase, WatchedShare;
import '../../recording/recording_parts.dart';
import '../../theme/backdrop.dart';
import '../app_interface.dart';
import '../call_dock.dart';
import '../interface_host.dart';
import '../scene_channel.dart';
import '../scene_fonts.dart';
import '../scene_motion.dart';
import '../scene_pages.dart';
import '../scene_people.dart';
import '../scene_rooms.dart';
import '../scene_screen.dart';
import '../scene_theme.dart';
import '../shrinking_text.dart';
import '../text_channels.dart';
import '../title_trims.dart';
import 'arcade_drawing.dart';
import 'arcade_look.dart';

final arcadeInterface = AppInterface(
  id: 'arcade',
  name: 'Arcade hall',
  about:
      'Voice channels are machines. People stand around the one they are in.',
  picture: (_) => const ArcadePicture(),
  build: (_, host) => _withFont(ArcadeInterface(host: host)),
  phone: PhoneInterface(
    build: (_, host) => _withFont(ArcadeInterface(host: host, isPhone: true)),
    call: (_) => ArcadeLook.hall,
    page: (_) => ArcadeLook.hall,
  ),
  pages: ArcadeLook.pages.of,
  trim: arcadeTrim,
  fonts: const [SceneFont.oswald],
);

Widget _withFont(Widget child) =>
    SceneFonts(fonts: const [SceneFont.oswald], child: child);

/// How much larger than usual the person has text, and 1 for smaller text.
double _grown(BuildContext context) =>
    max(1, MediaQuery.textScalerOf(context).scale(1));

/// The app as a hall of arcade machines: each voice channel is one, with its people around
/// it, and text channels are lit signs on the wall.
class ArcadeInterface extends StatefulWidget {
  const ArcadeInterface({super.key, required this.host, this.isPhone = false});

  final InterfaceHost host;

  /// Then the call and the messages are not on it, because the app shows those itself.
  final bool isPhone;

  @override
  State<ArcadeInterface> createState() => _ArcadeInterfaceState();
}

class _ArcadeInterfaceState extends State<ArcadeInterface> {
  final _scroll = ScrollController();
  final _places = <String, Places>{};
  bool _isBoardOpen = true;
  String? _callId;
  int? _wallId;

  InterfaceHost get host => widget.host;

  @override
  void initState() {
    super.initState();
    _callId = host.session.callChannel?.id;
    _wallId = _onWall?.id;
    host.session.calls.watching.state.addListener(_look);
  }

  /// The newest share that this person watches and that is not of their call, so that no
  /// machine at the front has it. It can be on another server.
  WatchedShare? get _onWall => host.session.calls.watching.state.value.watched
      .where(
        (one) =>
            one.phase != WatchPhase.ended &&
            one.channelId != host.session.callChannel?.id,
      )
      .lastOrNull;

  /// The screen on the wall stands first too.
  void _look() {
    final id = _onWall?.id;
    if (id == _wallId) return;
    _wallId = id;
    if (id != null && _scroll.hasClients) _scroll.jumpTo(0);
  }

  @override
  void didUpdateWidget(ArcadeInterface old) {
    super.didUpdateWidget(old);
    final callId = host.session.callChannel?.id;
    if (callId == _callId) return;
    _callId = callId;
    // The machine of the call stands first.
    if (callId != null && _scroll.hasClients) _scroll.jumpTo(0);
  }

  @override
  void dispose() {
    host.session.calls.watching.state.removeListener(_look);
    _scroll.dispose();
    super.dispose();
  }

  void _pick(Channel channel) {
    final isOpen = _isBoardOpen && channel.id == host.textChannel?.id;
    setState(() => _isBoardOpen = !isOpen);
    if (!isOpen) host.open(channel);
  }

  @override
  Widget build(BuildContext context) => SceneTheme(
    palette: ArcadeLook.hall,
    style: ArcadeLook.label.copyWith(fontSize: 16),
    child: ListenableBuilder(
      listenable: Listenable.merge([
        host.session.talking,
        host.recordings,
        host.session.calls.watching.state,
      ]),
      builder: (context, _) => WatchesHere(
        host: host,
        child: LayoutBuilder(builder: widget.isPhone ? _small : _large),
      ),
    ),
  );

  Widget _large(BuildContext context, BoxConstraints box) {
    final board = (box.maxWidth * 0.29).clamp(320.0, 620.0);
    final channel = _isBoardOpen ? host.textChannel : null;
    // It also stands at the top of the window.
    final hasName = box.maxHeight > 560 * _grown(context);
    return ColoredBox(
      color: ArcadeLook.wall,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _top(hasName: hasName),
                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, box) => SingleChildScrollView(
                            controller: _scroll,
                            child: _hall(context, box),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (channel != null)
                  SizedBox(width: board, child: _board(channel)),
              ],
            ),
          ),
          CallDock(
            host: host,
            style: ArcadeLook.label,
            holdsButtonsStill: true,
          ),
        ],
      ),
    );
  }

  /// For a phone: the signs, the machine of the call and all others, in one scroll.
  Widget _small(BuildContext context, BoxConstraints box) => ColoredBox(
    color: ArcadeLook.wall,
    child: SingleChildScrollView(
      controller: _scroll,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: _slidingSigns(context)),
              _pages(),
              const SizedBox(width: 6),
            ],
          ),
          // What the signs above leave, so that the names of a call are in view.
          _hall(
            context,
            box.copyWith(
              maxHeight: max(0, box.maxHeight - _slidingHeight(context)),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _pages() => ScenePages(
    host: host,
    colour: ArcadeLook.ink,
    style: ArcadeLook.label.copyWith(fontSize: 16),
  );

  /// The name of the server, and the signs.
  Widget _top({required bool hasName}) => Padding(
    padding: const EdgeInsets.fromLTRB(18, 8, 14, 8),
    child: Row(
      spacing: 14,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 190),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (hasName)
                Semantics(
                  header: true,
                  child: Text(
                    host.session.server?.name ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ArcadeLook.title.copyWith(fontSize: 26),
                  ),
                ),
              _pages(),
            ],
          ),
        ),
        Expanded(child: _signs()),
      ],
    ),
  );

  Widget _signs() => LayoutBuilder(
    builder: (context, box) {
      final all = textChannels(host.session);
      final width = 124.0 * _grown(context);
      final fits = max(1, box.maxWidth ~/ width);
      final hasMore = all.length > fits;
      final openId = host.textChannel?.id;
      final shown = firstChannels(
        all,
        hasMore ? max(1, fits - 1) : fits,
        openId,
      );
      return Row(
        children: [
          for (final channel in shown)
            Flexible(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: width * 1.4),
                child: _Sign(
                  channel,
                  isOpen: _isBoardOpen && channel.id == openId,
                  onTap: () => _pick(channel),
                ),
              ),
            ),
          if (hasMore)
            AllChannels(
              host: host,
              onOpened: () => setState(() => _isBoardOpen = true),
            ),
        ],
      );
    },
  );

  static double _slidingHeight(BuildContext context) =>
      34 + 24 * _grown(context);

  /// All of them, those with something new first.
  Widget _slidingSigns(BuildContext context) {
    final all = textChannels(host.session);
    final text = _grown(context);
    return SizedBox(
      height: _slidingHeight(context),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.only(left: 8),
        children: [
          for (final channel in [
            ...all.where((one) => one.unread > 0),
            ...all.where((one) => one.unread == 0),
          ])
            Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: 180 * text),
                child: _Sign(
                  channel,
                  isOpen: false,
                  height: 48,
                  onTap: () => host.open(channel),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// The messages, on a board with a lit frame.
  Widget _board(Channel channel) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 12, 14, 12),
    child: Material(
      color: ArcadeLook.hall.main,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: ArcadeLook.glow, width: 3),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: SceneChannel(
          host: host,
          channel: channel,
          onClose: () => setState(() => _isBoardOpen = false),
        ),
      ),
    ),
  );

  /// The machine of the call in a row of its own, and all others in rows behind it.
  Widget _hall(BuildContext context, BoxConstraints box) {
    // It keeps its place while another server is on screen.
    final mine = host.session.callChannel;
    final callId = mine?.id;
    final others = [
      for (final room in host.session.voiceChannels)
        if (room.id != callId) room,
    ];
    final rooms = [?mine, ...others];
    final onWall = _onWall;
    if (rooms.isEmpty && onWall == null) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Text('There is no voice channel here.'),
      );
    }
    final text = _grown(context);
    final width = box.maxWidth;
    // Room for the name and the buttons of a stream. On a phone held sideways the names of
    // the call matter more, and a press on the small picture opens the usual page.
    final double forStream = !_isScreenOn(host, channelId: callId)
        ? 0
        : width <= _Machine.wideFrom
        ? 480 * text
        : widget.isPhone
        ? 0
        : 400 * text;
    final colours = coloursOf([
      for (final room in rooms) room.id,
    ], ArcadeLook.cabinets.length);
    final inRow = max(1, width ~/ (270 * text));
    // The first of the others show, so that everyone sees that there are more.
    final double mineHeight = (box.maxHeight * (others.isEmpty ? 1 : 0.64))
        .clamp(
          max(forStream, min(280 * text, max(200 * text, box.maxHeight))),
          680 * text,
        );
    // Pictures of very many rows would take more memory than they are worth.
    final isStill = rooms.length <= 16;
    final rows = [
      for (var from = 0; from < others.length; from += inRow)
        others.sublist(from, min(from + inRow, others.length)),
    ];
    bool isBusy(List<Channel> row) =>
        row.any((room) => host.session.callers(room.id).isNotEmpty);
    double heightOf(List<Channel> row) => (isBusy(row) ? 292 : 196) * text;
    final wallHeight = min(
      max(260 * text, box.maxHeight * 0.7),
      width * 9 / 16 + 80 * text,
    );
    final needed = [
      if (onWall != null) wallHeight,
      if (mine != null) mineHeight,
      for (final row in rows) heightOf(row),
    ].fold(0.0, (sum, height) => sum + height);
    // Few machines get what is free, up to a point.
    final grow = (box.maxHeight / needed).clamp(1.0, 1.3);
    final rest = box.maxHeight - needed * grow;
    _Machine machine(
      Channel room, {
      required bool hasPeople,
      ValueNotifier<double>? time,
    }) => _Machine(
      key: ValueKey(room.id),
      host: host,
      room: room,
      colour: ArcadeLook.cabinets[colours[room.id]!],
      places: _places[room.id] ??= Places(),
      isPhone: widget.isPhone,
      hasPeople: hasPeople,
      time: time,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (onWall != null)
          _Row(
            height: wallHeight * grow,
            floor: 34,
            seed: 1,
            isStill: isStill,
            child: _WallScreen(host: host, channelId: onWall.channelId),
          ),
        if (mine != null)
          _Row(
            height: mineHeight * grow,
            floor: mineHeight * grow * 0.3,
            seed: 1,
            isStill: isStill,
            child: SceneMotion(
              // A moving picture on the glass is enough.
              isLively:
                  !_isScreenOn(host) &&
                  sceneCallers(host, mine).any((one) => one.isTalking),
              step: const Duration(milliseconds: 100),
              builder: (_, time) => machine(mine, hasPeople: true, time: time),
            ),
          ),
        for (final (index, row) in rows.indexed)
          _Row(
            height: heightOf(row) * grow,
            floor: isBusy(row) ? 74 * text : 34,
            seed: 2 + index,
            isStill: isStill,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var n = 0; n < inRow; n++)
                  Expanded(
                    child: n < row.length
                        ? machine(row[n], hasPeople: isBusy(row))
                        : const SizedBox.shrink(),
                  ),
              ],
            ),
          ),
        // The carpet goes on to the edge.
        if (rest > 1)
          _Row(
            height: rest,
            floor: rest,
            seed: 0,
            isStill: isStill,
            child: const SizedBox.shrink(),
          ),
      ],
    );
  }
}

/// Whether a moving picture is on a screen here, so that the rest can stand still.
bool _isScreenOn(InterfaceHost host, {String? channelId}) =>
    host.session.calls.watching.state.value.watched.any(
      (one) =>
          one.hasPicture && (channelId == null || one.channelId == channelId),
    );

/// A screen on the wall, for a share outside of the call.
class _WallScreen extends StatelessWidget {
  const _WallScreen({required this.host, required this.channelId});

  final InterfaceHost host;
  final String channelId;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 14, 12, 18),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1100),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: ArcadeLook.glass,
            border: Border.all(color: ArcadeLook.metal, width: 5),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Padding(
            padding: const EdgeInsets.all(5),
            child: SceneScreen(
              host: host,
              channelId: channelId,
              style: ArcadeLook.label.copyWith(fontSize: 15),
              whenOff: const SizedBox.shrink(),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Machines beside each other, with the wall and the carpet behind them.
class _Row extends StatelessWidget {
  const _Row({
    required this.height,
    required this.floor,
    required this.seed,
    required this.isStill,
    required this.child,
  });

  final double height;
  final double floor;
  final int seed;
  final bool isStill;
  final Widget child;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: Stack(
      fit: StackFit.expand,
      children: [
        IgnorePointer(
          child: LayoutBuilder(
            builder: (context, box) {
              final painter = HallPainter(floor: floor, seed: seed);
              return isStill
                  ? StillScene(
                      size: box.biggest,
                      pixelRatio: MediaQuery.devicePixelRatioOf(context),
                      ground: ArcadeLook.wall,
                      painter: painter,
                    )
                  : CustomPaint(painter: painter);
            },
          ),
        ),
        child,
      ],
    ),
  );
}

/// A text channel as a sign on the wall. It is lit while there is something to read.
class _Sign extends StatelessWidget {
  const _Sign(
    this.channel, {
    required this.isOpen,
    required this.onTap,
    this.height = 40,
  });

  final Channel channel;
  final bool isOpen;
  final double height;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isFresh = channel.unread > 0;
    final (back, edge, ink) = isOpen
        ? (ArcadeLook.ink, ArcadeLook.ink, ArcadeLook.night)
        : isFresh
        ? (ArcadeLook.lamp, ArcadeLook.lamp, ArcadeLook.night)
        : (ArcadeLook.night, ArcadeLook.dust, ArcadeLook.ink);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Semantics(
        button: true,
        expanded: isOpen,
        child: Material(
          color: back,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: edge, width: 2),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: height, minWidth: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                child: Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: ChannelName(
                    channel,
                    style: ArcadeLook.label.copyWith(fontSize: 16, color: ink),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A voice channel: the machine, and everyone who is there.
class _Machine extends StatelessWidget {
  const _Machine({
    super.key,
    required this.host,
    required this.room,
    required this.colour,
    required this.places,
    required this.isPhone,
    required this.hasPeople,
    this.time,
  });

  final InterfaceHost host;
  final Channel room;
  final Color colour;
  final Places places;
  final bool isPhone;

  /// From this width on, the people stand beside the machine of the call.
  static const wideFrom = 640.0;

  /// Whether there is someone at it, or at one beside it. All in a row are alike.
  final bool hasPeople;

  /// Null for a machine that this person is not at.
  final ValueNotifier<double>? time;

  @override
  Widget build(BuildContext context) {
    final callers = sceneCallers(host, room);
    return LayoutBuilder(
      builder: (context, box) => time != null && box.maxWidth > wideFrom
          ? _wide(context, box, callers)
          : _narrow(context, box, callers),
    );
  }

  /// For the machine of the call: people stand at both sides.
  Widget _wide(
    BuildContext context,
    BoxConstraints box,
    List<SceneCaller> all,
  ) {
    final text = _grown(context);
    // A low window needs the room for the glass.
    final foot = (box.maxHeight < 260 * text ? 34.0 : 56.0) * text;
    final screen = box.maxHeight - 14 - 26 - _signHeight(text) - _desk - foot;
    final double width = ((screen - 20) * 16 / 9 + 30).clamp(
      min(290 * text, box.maxWidth * 0.5),
      box.maxWidth * 0.52,
    );
    final side = (box.maxWidth - width) / 2 - 10;
    final least = 88.0 * text;
    final perSide = max(1, side ~/ least);
    final shown = places.pick(all, perSide * 2);
    final colours = _coloursOf(all);
    final left = (shown.length + 1) ~/ 2;
    Widget half(List<SceneCaller> callers) => SizedBox(
      width: side,
      child: _People(
        host: host,
        callers: callers,
        colours: colours,
        time: time,
        height: min(box.maxHeight * 0.62, 250),
        most: max(left, 1),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 14, 10, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          half(shown.sublist(0, left)),
          SizedBox(
            width: width,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 26),
              child: _case(
                context,
                height: box.maxHeight - 14 - 26,
                foot: foot,
                callers: all,
                below: shown.length < all.length
                    ? _more(all.length - shown.length)
                    : null,
              ),
            ),
          ),
          half(shown.sublist(left)),
        ],
      ),
    );
  }

  /// People stand in front of the foot of the machine.
  Widget _narrow(
    BuildContext context,
    BoxConstraints box,
    List<SceneCaller> all,
  ) {
    final text = _grown(context);
    final people = !hasPeople ? 0.0 : min(box.maxHeight * 0.42, 150.0 * text);
    final least = (time == null ? 62.0 : 76.0) * text;
    final fits = max(1, (box.maxWidth - 16) ~/ least);
    final hasMore = all.length > fits;
    final shown = places.pick(all, hasMore ? max(1, fits - 1) : fits);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
      child: Stack(
        children: [
          Positioned(
            left: 14,
            right: 14,
            top: 0,
            bottom: hasPeople ? 24 * text : 14,
            child: LayoutBuilder(
              builder: (context, inner) => _case(
                context,
                height: inner.maxHeight,
                foot: max(18, people - 24 * text - 8),
                callers: all,
              ),
            ),
          ),
          if (all.isNotEmpty)
            Positioned(
              left: 0,
              right: 0,
              bottom: 2,
              height: people,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: _People(
                      host: host,
                      callers: shown,
                      colours: _coloursOf(all),
                      time: time,
                      height: people,
                      most: shown.length,
                    ),
                  ),
                  if (hasMore) _more(all.length - shown.length),
                ],
              ),
            ),
        ],
      ),
    );
  }

  static const _desk = 52.0;
  static double _signHeight(double text) => 14 + 24 * text;

  Map<String, int> _coloursOf(List<SceneCaller> all) =>
      coloursOf([for (final one in all) one.id], ArcadeLook.people.length);

  Widget _more(int count) => TextButton(
    style: TextButton.styleFrom(
      backgroundColor: ArcadeLook.plate,
      foregroundColor: ArcadeLook.ink,
      minimumSize: Size(48, isPhone ? 48 : 36),
      padding: const EdgeInsets.symmetric(horizontal: 10),
    ),
    onPressed: () => time == null ? host.open(room) : host.openCall(),
    child: Text(
      'and $count more',
      textAlign: TextAlign.center,
      style: ArcadeLook.label.copyWith(fontSize: 15),
    ),
  );

  /// The machine itself, with its name, its screen and its button.
  Widget _case(
    BuildContext context, {
    required double height,
    required double foot,
    required List<SceneCaller> callers,
    Widget? below,
  }) {
    final text = _grown(context);
    final sign = _signHeight(text);
    final parts = MachineParts(
      sign: sign,
      screen: max(0, height - sign - _desk - foot),
      desk: _desk,
      foot: foot,
    );
    return CustomPaint(
      painter: MachinePainter(
        parts: parts,
        colour: colour,
        isLit: callers.isNotEmpty,
      ),
      child: SizedBox(
        height: height,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: sign,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (time case final time?)
                    IgnorePointer(
                      child: RepaintBoundary(
                        child: CustomPaint(painter: LampsPainter(time: time)),
                      ),
                    ),
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: Tooltip(
                        message: room.name,
                        excludeFromSemantics: true,
                        child: ShrinkingText(
                          room.name,
                          style: ArcadeLook.title.copyWith(fontSize: 19),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(
              height: parts.screen,
              child: Padding(
                // The case has a frame of 15, and the shadow of the glass is the rest.
                padding: const EdgeInsets.symmetric(horizontal: 17),
                child: _Screen(
                  host: host,
                  room: room,
                  callers: callers,
                  isOfCall: time != null,
                ),
              ),
            ),
            SizedBox(
              height: _desk,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 7, 14, 3),
                child: Center(child: _button()),
              ),
            ),
            SizedBox(
              height: foot,
              child: below == null
                  ? null
                  : Center(child: FittedBox(child: below)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _button() {
    final door = RoomDoor.of(host, room);
    final isLit = door == RoomDoor.canJoin;
    final ink = isLit ? ArcadeLook.night : ArcadeLook.ink;
    return FilledButton(
      style: FilledButton.styleFrom(
        backgroundColor: isLit ? ArcadeLook.lamp : ArcadeLook.night,
        foregroundColor: ink,
        disabledBackgroundColor: ArcadeLook.night,
        disabledForegroundColor: ArcadeLook.ink,
        minimumSize: const Size(48, 40),
        padding: const EdgeInsets.symmetric(horizontal: 22),
        shape: const StadiumBorder(),
      ),
      // The call can be on another server, which only the page of the call knows.
      onPressed: door == RoomDoor.inside
          ? host.openCall
          : door.actionOn(host, room),
      child: Semantics(
        label: door.spoken(room),
        excludeSemantics: true,
        child: ShrinkingText(switch (door) {
          RoomDoor.joining => 'Joining…',
          RoomDoor.inside => 'You are here',
          RoomDoor.canJoin => 'Join',
          RoomDoor.shut => 'Look',
        }, style: ArcadeLook.label.copyWith(fontSize: 17, color: ink)),
      ),
    );
  }
}

/// What is on the glass: how many people are here and who records.
class _Screen extends StatelessWidget {
  const _Screen({
    required this.host,
    required this.room,
    required this.callers,
    required this.isOfCall,
  });

  final InterfaceHost host;
  final Channel room;
  final List<SceneCaller> callers;

  /// Then a share that this person watches is on it. Others are on the wall.
  final bool isOfCall;

  @override
  Widget build(BuildContext context) {
    final recorders = recordersInWords(host, room, callers);
    final recording = recorders == null
        ? null
        : Tooltip(
            message: recorders,
            excludeFromSemantics: true,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 5,
              children: [
                const Icon(recordingIcon, size: 17, color: ArcadeLook.lamp),
                Flexible(
                  child: Text(
                    recorders,
                    style: ArcadeLook.label.copyWith(fontSize: 14),
                  ),
                ),
              ],
            ),
          );
    final isOn =
        isOfCall &&
        host.session.calls.watching.state.value.watched.any(
          (one) => one.channelId == room.id,
        );
    final sharers = sharersOf(host, channelId: room.id);
    Widget shared(Widget whenOff) => !isOfCall
        ? whenOff
        : SceneScreen(
            host: host,
            channelId: room.id,
            style: ArcadeLook.label.copyWith(fontSize: 15),
            whenOff: whenOff,
          );
    return ColoredBox(
      color: ArcadeLook.glass,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Never behind a picture.
          if (isOn && recording != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              child: Center(heightFactor: 1, child: recording),
            ),
          Expanded(
            child: shared(
              Stack(
                fit: StackFit.expand,
                children: [
                  IgnorePointer(
                    child: CustomPaint(
                      painter: IdlePainter(kind: steadyNumber(room.id)),
                    ),
                  ),
                  Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      child: Column(
                        spacing: 4,
                        children: [
                          // First, because a low glass has no room for the rest.
                          ?recording,
                          if (sharers.isNotEmpty)
                            SharerLines(
                              host: host,
                              sharers: sharers,
                              style: ArcadeLook.label.copyWith(fontSize: 14),
                            ),
                          Text(
                            countInWords(host, room),
                            textAlign: TextAlign.center,
                            style: ArcadeLook.label.copyWith(
                              fontSize: 17,
                              color: ArcadeLook.glow,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// People beside each other, with their feet on one line.
class _People extends StatelessWidget {
  const _People({
    required this.host,
    required this.callers,
    required this.colours,
    required this.time,
    required this.height,
    required this.most,
  });

  final InterfaceHost host;
  final List<SceneCaller> callers;
  final Map<String, int> colours;
  final ValueNotifier<double>? time;

  /// Of the figures with their names.
  final double height;

  /// How many places there are, so that all people are equally large.
  final int most;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      if (callers.isEmpty) return const SizedBox.shrink();
      final words = 26.0 * _grown(context);
      final width = min(box.maxWidth / most, max(height * 0.75, 84.0));
      final scale = min(
        (width - 4) / Player.size.width,
        max(20.0, height - words) / Player.size.height,
      );
      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final caller in callers)
            SizedBox(
              key: ValueKey(caller.id),
              width: width,
              child: CallerFigure(
                host: host,
                caller: caller,
                child: _Standing(
                  caller,
                  colour: colours[caller.id]!,
                  time: time,
                  scale: scale,
                ),
              ),
            ),
        ],
      );
    },
  );
}

class _Standing extends StatelessWidget {
  const _Standing(
    this.caller, {
    required this.colour,
    required this.time,
    required this.scale,
  });

  final SceneCaller caller;
  final int colour;
  final ValueNotifier<double>? time;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final body = Player(
      userId: caller.id,
      colour: colour,
      isTalking: caller.isTalking,
      isMe: caller.isMe,
      scale: scale,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: Player.size.height * scale,
          child: Stack(
            alignment: Alignment.bottomCenter,
            clipBehavior: Clip.none,
            children: [
              ExcludeSemantics(
                // Alone in its layer, so that nothing around it is drawn again.
                child: time != null && caller.isTalking
                    ? RepaintBoundary(
                        child: Drifting(
                          time: time!,
                          // Up and down on their toes.
                          offset: (time) =>
                              Offset(0, -5 * scale * sin(time * 7).abs()),
                          child: body,
                        ),
                      )
                    : body,
              ),
              Positioned(bottom: 2, child: CallerSigns(caller)),
              if (caller.isTalking)
                Positioned(
                  top: -6,
                  right: 0,
                  child: TalkingSign(
                    colour: ArcadeLook.lamp,
                    ink: ArcadeLook.night,
                    size: (scale * 40).clamp(24, 34),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 2),
        DecoratedBox(
          decoration: BoxDecoration(
            color: ArcadeLook.plate,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            child: Text(
              caller.isMe ? 'You' : caller.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: ArcadeLook.label.copyWith(fontSize: 15),
            ),
          ),
        ),
      ],
    );
  }
}
