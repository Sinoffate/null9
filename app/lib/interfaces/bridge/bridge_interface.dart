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
import '../scene_screen.dart';
import '../scene_theme.dart';
import '../shrinking_text.dart';
import '../text_channels.dart';
import '../title_trims.dart';
import 'bridge_drawing.dart';
import 'bridge_look.dart';

final bridgeInterface = AppInterface(
  id: 'starship_bridge',
  name: 'Starship bridge',
  about: 'Channels are decks. Your call is the crew, and a stream is on the main screen.',
  picture: (_) => const BridgePicture(),
  build: (_, host) => _withFont(BridgeInterface(host: host)),
  phone: PhoneInterface(
    build: (_, host) => _withFont(BridgeInterface(host: host, isPhone: true)),
    call: (_) => BridgeLook.hull,
    page: (_) => BridgeLook.log,
  ),
  pages: BridgeLook.pages.of,
  trim: bridgeTrim,
  fonts: const [SceneFont.chakraPetch],
);

Widget _withFont(Widget child) =>
    SceneFonts(fonts: const [SceneFont.chakraPetch], child: child);

/// Room for words that are larger than usual.
double _grown(BuildContext context, double height) =>
    height * max(1, MediaQuery.textScalerOf(context).scale(1));

TextStyle _label(double size, [Color? colour]) =>
    BridgeLook.label.copyWith(fontSize: size, color: colour);

/// The app as a starship: voice channels are decks, everyone in this person's call sits at a
/// station on the bridge, and the text channels are the log.
class BridgeInterface extends StatefulWidget {
  const BridgeInterface({super.key, required this.host, this.isPhone = false});

  final InterfaceHost host;

  /// Then the call and the log are not on it, because the app shows those itself.
  final bool isPhone;

  @override
  State<BridgeInterface> createState() => _BridgeInterfaceState();
}

class _BridgeInterfaceState extends State<BridgeInterface> {
  final _stations = Places();
  bool _isLogOpen = true;

  InterfaceHost get host => widget.host;

  /// The stars and the lights move only while someone in the call talks, so that a quiet
  /// bridge costs nothing.
  bool get _isLively {
    final call = host.session.callChannel;
    return call != null &&
        host.session
            .callers(call.id)
            .keys
            .any((id) => host.session.isTalkingIn(call.id, id));
  }

  @override
  Widget build(BuildContext context) => SceneTheme(
    palette: BridgeLook.hull,
    style: _label(16),
    child: WatchesHere(
      host: host,
      child: ListenableBuilder(
        listenable: Listenable.merge([
          host.session.talking,
          host.session.calls.state,
          host.session.calls.watching.state,
          host.recordings,
        ]),
        builder: (context, _) => SceneMotion(
          isLively: _isLively,
          // Slow lights and stars look no better with more.
          step: const Duration(milliseconds: 100),
          builder: widget.isPhone ? _small : _ship,
        ),
      ),
    ),
  );

  Widget _ship(BuildContext context, ValueNotifier<double> time) =>
      LayoutBuilder(
        builder: (context, box) {
          final width = box.maxWidth;
          final channel = _isLogOpen ? host.textChannel : null;
          return ColoredBox(
            color: BridgeLook.seam,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 6,
                    children: [
                      SizedBox(
                        width: (width * 0.21).clamp(252.0, 380.0),
                        child: _Decks(host: host),
                      ),
                      Expanded(
                        child: _Bridge(
                          host: host,
                          places: _stations,
                          time: time,
                        ),
                      ),
                      SizedBox(
                        width: channel == null
                            ? 168
                            : (width * 0.28).clamp(316.0, 640.0),
                        child: _Log(
                          host: host,
                          channel: channel,
                          onOpened: () => setState(() => _isLogOpen = true),
                          onClosed: () => setState(() => _isLogOpen = false),
                        ),
                      ),
                    ],
                  ),
                ),
                CallDock(
                  host: host,
                  style: BridgeLook.label,
                  holdsButtonsStill: true,
                ),
              ],
            ),
          );
        },
      );

  /// For a phone: the log, the bridge and the decks below each other, in one long scroll.
  Widget _small(BuildContext context, ValueNotifier<double> time) =>
      LayoutBuilder(
        builder: (context, box) {
          final hasBridge =
              host.session.callChannel != null ||
              host.session.calls.watching.state.value.watched.isNotEmpty ||
              sharersOf(host).isNotEmpty;
          final rooms = host.session.voiceChannels;
          final bridge = hasBridge
              ? SizedBox(
                  height: _Bridge.heightOnPhone(context, host, box),
                  child: _Bridge(
                    host: host,
                    places: _stations,
                    time: time,
                    isPhone: true,
                  ),
                )
              : null;
          // On a phone held sideways, the people in the call come first.
          final isLow = hasBridge && _isLow(context);
          return ColoredBox(
            color: BridgeLook.seam,
            child: ListView(
              children: [
                if (isLow) ?bridge,
                ColoredBox(
                  color: BridgeLook.log.main,
                  child: Padding(
                    padding: isLow
                        ? const EdgeInsets.fromLTRB(12, 4, 8, 4)
                        : const EdgeInsets.fromLTRB(12, 4, 8, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          spacing: 12,
                          children: [
                            if (isLow) ...[
                              Text('Log', style: _label(20)),
                              Expanded(child: _keysInRow()),
                            ] else
                              Expanded(child: Text('Log', style: _label(20))),
                            _pages(host),
                          ],
                        ),
                        if (!isLow) _LogKeys(host: host),
                      ],
                    ),
                  ),
                ),
                if (!isLow) ?bridge,
                if (rooms.isEmpty) const _NoDecks(),
                for (final (index, room) in rooms.indexed)
                  _Deck(
                    key: ValueKey(room.id),
                    host: host,
                    room: room,
                    number: index + 1,
                  ),
              ],
            ),
          );
        },
      );

  Widget _keysInRow() => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      spacing: 8,
      children: [
        for (final one in textChannels(host.session))
          _LogKey(one, isOpen: false, onTap: () => host.open(one)),
      ],
    ),
  );
}

/// As on a phone held sideways.
bool _isLow(BuildContext context) => MediaQuery.sizeOf(context).height < 480;

Widget _pages(InterfaceHost host) =>
    ScenePages(host: host, colour: BridgeLook.ink, style: _label(16));

class _NoDecks extends StatelessWidget {
  const _NoDecks();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.all(20),
    child: Text('There is no voice channel here.'),
  );
}

/// The ship cut open: every voice channel is a deck.
class _Decks extends StatelessWidget {
  const _Decks({required this.host});

  final InterfaceHost host;

  @override
  Widget build(BuildContext context) {
    final rooms = host.session.voiceChannels;
    return LayoutBuilder(
      builder: (context, box) => ColoredBox(
        color: BridgeLook.wallLow,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 6, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        // It also stands at the top of the window.
                        host.session.server?.name ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _label(21),
                      ),
                    ),
                  ),
                  _pages(host),
                ],
              ),
            ),
            Expanded(
              child: rooms.isEmpty
                  ? const _NoDecks()
                  : ListView.builder(
                      itemCount: rooms.length,
                      itemBuilder: (context, index) => _Deck(
                        key: ValueKey(rooms[index].id),
                        host: host,
                        room: rooms[index],
                        number: index + 1,
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One voice channel, with a button and everyone in it.
class _Deck extends StatefulWidget {
  const _Deck({
    super.key,
    required this.host,
    required this.room,
    required this.number,
  });

  final InterfaceHost host;
  final Channel room;
  final int number;

  @override
  State<_Deck> createState() => _DeckState();
}

class _DeckState extends State<_Deck> {
  final _places = Places();

  @override
  Widget build(BuildContext context) {
    final _Deck(:host, :room, :number) = widget;
    final door = RoomDoor.of(host, room);
    final callers = sceneCallers(host, room);
    final recorders = recordersInWords(host, room, callers);
    final isMine = door == RoomDoor.inside;
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      color: isMine ? BridgeLook.myDeck : BridgeLook.deck,
      child: Stack(
        children: [
          // The lift. A screen reader leaves the number out, because it is only made up.
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            child: ExcludeSemantics(
              child: Container(
                width: 38,
                color: BridgeLook.seam,
                alignment: Alignment.center,
                child: Container(
                  width: 28,
                  height: 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: isMine ? BridgeLook.mint : BridgeLook.panel,
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: FittedBox(
                    child: Text(
                      '$number',
                      style: _label(
                        17,
                        isMine ? BridgeLook.night : BridgeLook.ink,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(48, 8, 8, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 5,
              children: [
                Row(
                  spacing: 8,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Tooltip(
                            message: room.name,
                            excludeFromSemantics: true,
                            child: Text(
                              room.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: _label(18),
                            ),
                          ),
                          Text(countInWords(host, room), style: _label(14)),
                        ],
                      ),
                    ),
                    _button(door),
                  ],
                ),
                if (recorders != null)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 5,
                    children: [
                      const Icon(
                        recordingIcon,
                        size: 17,
                        color: BridgeLook.amber,
                      ),
                      Expanded(child: Text(recorders, style: _label(14))),
                    ],
                  ),
                // Those in this person's own call sit on the bridge.
                if (!isMine && callers.isNotEmpty) _heads(callers),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _button(RoomDoor door) {
    final canJoin = door == RoomDoor.canJoin;
    final ink = canJoin ? BridgeLook.night : BridgeLook.ink;
    return FilledButton(
      style: FilledButton.styleFrom(
        backgroundColor: canJoin ? BridgeLook.mint : BridgeLook.panel,
        foregroundColor: ink,
        disabledBackgroundColor: BridgeLook.panel,
        disabledForegroundColor: BridgeLook.ink,
        minimumSize: const Size(48, 38),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      onPressed: door.actionOn(widget.host, widget.room),
      child: Text(
        switch (door) {
          RoomDoor.joining => 'Joining…',
          RoomDoor.inside => 'Here',
          RoomDoor.canJoin => 'Join',
          RoomDoor.shut => 'Look',
        },
        semanticsLabel: door.spoken(widget.room),
        style: _label(15, ink),
      ),
    );
  }

  Widget _heads(List<SceneCaller> all) {
    // Laid out by a count of places, because the row takes its height from what is in it.
    const most = 4;
    final hasMore = all.length > most;
    final shown = _places.pick(all, hasMore ? most - 1 : most);
    final colours = coloursOf([
      for (final caller in all) caller.id,
    ], BridgeLook.crew.length);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final caller in shown)
          Expanded(
            key: ValueKey(caller.id),
            child: CallerFigure(
              host: widget.host,
              caller: caller,
              child: _Head(caller, colour: colours[caller.id]!),
            ),
          ),
        if (hasMore)
          Expanded(
            child: TextButton(
              style: TextButton.styleFrom(
                foregroundColor: BridgeLook.ink,
                padding: EdgeInsets.zero,
              ),
              onPressed: () => widget.host.open(widget.room),
              child: Text(
                'and ${all.length - shown.length} more',
                textAlign: TextAlign.center,
                style: _label(13),
              ),
            ),
          )
        else
          Spacer(flex: max(1, most - shown.length)),
      ],
    );
  }
}

/// Someone on another deck.
class _Head extends StatelessWidget {
  const _Head(this.caller, {required this.colour});

  final SceneCaller caller;
  final int colour;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      SizedBox(
        height: 40,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.topCenter,
          children: [
            CrewMember(
              userId: caller.id,
              colour: colour,
              scale: 0.44,
              isHeadOnly: true,
            ),
            if (caller.isTalking)
              const Positioned(
                left: 0,
                child: TalkingSign(
                  colour: BridgeLook.amber,
                  ink: BridgeLook.night,
                  size: 20,
                ),
              ),
          ],
        ),
      ),
      FittedBox(fit: BoxFit.scaleDown, child: CallerSigns(caller)),
      Text(
        caller.isMe ? 'You' : caller.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: _label(13),
      ),
    ],
  );
}

/// The main screen, and the stations of everyone in this person's call.
class _Bridge extends StatelessWidget {
  const _Bridge({
    required this.host,
    required this.places,
    required this.time,
    this.isPhone = false,
  });

  final InterfaceHost host;
  final Places places;
  final ValueNotifier<double> time;
  final bool isPhone;

  static const _gap = 10.0;

  static int _inRowOnPhone(double width) => max(1, width ~/ 90);
  static int _rowsOnPhone(int count, int inRow) => count > inRow ? 2 : 1;

  /// How high it is on a phone, where it scrolls with everything else.
  static double heightOnPhone(
    BuildContext context,
    InterfaceHost host,
    BoxConstraints box,
  ) {
    final isOn = host.session.calls.watching.state.value.watched.isNotEmpty;
    // Stars need less room than a picture, and the crew comes into view sooner.
    final screen = isOn
        ? min(box.maxWidth * 9 / 16 + 76, max(220.0, box.maxHeight * 0.9))
        : min(box.maxWidth * 0.46, 220.0);
    final call = host.session.callChannel;
    if (call == null) return max(screen, _grown(context, 170));
    final rows = _rowsOnPhone(
      host.session.callers(call.id).length,
      _inRowOnPhone(box.maxWidth - 24),
    );
    final crew = rows * (_Station.heightIn(context, 0.9) + _gap) + 14;
    // Held sideways, everyone is in view below the stars, and the log begins there too.
    return !isOn && _isLow(context)
        ? crew + max(90, min(screen, box.maxHeight - crew - 56))
        : crew + screen;
  }

  /// How large the people are, and how many places there are for them: the largest that seat
  /// everyone and leave enough of the screen, which is more while something is on it.
  ({double scale, int inRow, int rows}) _seats(
    BuildContext context,
    int count,
    Size room, {
    required bool isOn,
  }) {
    int inRowAt(double scale) => max(1, room.width ~/ (112 * scale));
    double restAt(double scale, int rows) =>
        room.height - rows * (_Station.heightIn(context, scale) + _gap) - 14;
    if (isPhone) {
      final inRow = _inRowOnPhone(room.width);
      return (scale: 0.9, inRow: inRow, rows: _rowsOnPhone(count, inRow));
    }
    if (count == 0) return (scale: 1, inRow: inRowAt(1), rows: 1);
    final wanted = room.height * (isOn ? 0.6 : 0.42);
    // One row looks most like a bridge, unless people would be small in it.
    for (final (rows, smallest) in [(1, 1.2), (2, 0.95), (1, 0.95)]) {
      for (var scale = 2.4; scale > smallest; scale -= 0.1) {
        if (inRowAt(scale) * rows >= count && restAt(scale, rows) >= wanted) {
          return (scale: scale, inRow: inRowAt(scale), rows: rows);
        }
      }
    }
    const least = 0.9;
    final inRow = inRowAt(least);
    var rows = 1;
    while (inRow * rows < count && restAt(least, rows + 1) >= 180) {
      rows++;
    }
    return (scale: least, inRow: inRow, rows: rows);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final room = host.session.callChannel;
      final callers = room == null
          ? const <SceneCaller>[]
          : sceneCallers(host, room);
      final width = box.maxWidth - 24;
      final isOn = host.session.calls.watching.state.value.watched.isNotEmpty;
      final (:scale, :inRow, :rows) = _seats(
        context,
        callers.length,
        Size(width, box.maxHeight),
        isOn: isOn,
      );
      final height = _Station.heightIn(context, scale, isEmpty: room == null);
      // On a phone without a call there is only the screen.
      final hasCrew = !isPhone || room != null;
      final crew = hasCrew ? rows * (height + _gap) + 14 : 0.0;
      final screen = box.maxHeight - crew;
      final stage = Stack(
        fit: StackFit.expand,
        children: [
          IgnorePointer(
            child: StillScene(
              size: Size(box.maxWidth, max(box.maxHeight, crew)),
              pixelRatio: MediaQuery.devicePixelRatioOf(context),
              ground: BridgeLook.floor,
              painter: RoomPainter(
                floorAt: max(0, screen) + (room == null ? 0 : height * 0.45),
              ),
            ),
          ),
          Column(
            children: [
              // With many warnings there can be no room for it. The panel about the call
              // still says what this person watches.
              if (screen >= 90)
                SizedBox(
                  height: screen,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
                    child: Center(
                      child: _MainScreen(host: host, time: time),
                    ),
                  ),
                ),
              if (hasCrew)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
                    child: _crew(room, callers, inRow, rows, width, scale),
                  ),
                ),
            ],
          ),
        ],
      );
      if (box.maxHeight >= crew) return stage;
      return SingleChildScrollView(
        child: SizedBox(height: crew, child: stage),
      );
    },
  );

  Widget _crew(
    Channel? room,
    List<SceneCaller> all,
    int inRow,
    int rows,
    double width,
    double scale,
  ) {
    if (room == null || all.isEmpty) {
      final count = min(inRow, 5);
      return ExcludeSemantics(
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          spacing: _gap,
          children: [
            for (var n = 0; n < count; n++)
              Flexible(child: _Station.empty(scale: scale)),
          ],
        ),
      );
    }
    final most = inRow * rows;
    final hasMore = all.length > most;
    final shown = places.pick(all, hasMore ? max(1, most - 1) : most);
    final colours = coloursOf([
      for (final caller in all) caller.id,
    ], BridgeLook.crew.length);
    final count = shown.length + (hasMore ? 1 : 0);
    // Both rows as full as each other.
    final perRow = min(inRow, (count / rows).ceil());
    final one = min(width / perRow - _gap, 210.0 * scale);
    final stations = [
      for (final caller in shown)
        SizedBox(
          key: ValueKey(caller.id),
          width: one,
          child: CallerFigure(
            host: host,
            caller: caller,
            child: _Station(
              caller,
              colour: colours[caller.id]!,
              time: time,
              scale: scale,
            ),
          ),
        ),
      if (hasMore)
        SizedBox(
          width: one,
          child: TextButton(
            style: TextButton.styleFrom(
              foregroundColor: BridgeLook.ink,
              backgroundColor: BridgeLook.desk,
            ),
            onPressed: () => host.open(room),
            child: Text(
              'and ${all.length - shown.length} more',
              textAlign: TextAlign.center,
              style: _label(16),
            ),
          ),
        ),
    ];
    return Column(
      mainAxisAlignment: MainAxisAlignment.end,
      spacing: _gap,
      children: [
        for (var from = 0; from < stations.length; from += perRow)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            spacing: _gap,
            children: stations.sublist(
              from,
              min(from + perRow, stations.length),
            ),
          ),
      ],
    );
  }
}

/// The large screen at the front, with stars while it shows nothing else.
class _MainScreen extends StatelessWidget {
  const _MainScreen({required this.host, required this.time});

  final InterfaceHost host;
  final ValueNotifier<double> time;

  @override
  Widget build(BuildContext context) {
    final sharers = [
      for (final sharer in sharersOf(host))
        if (mayWatch(host, sharer)) sharer,
    ];
    final isInCall = host.session.callChannel != null;
    final isOn = host.session.calls.watching.state.value.watched.isNotEmpty;
    return LayoutBuilder(
      builder: (context, box) => Container(
        width: min(box.maxWidth, box.maxHeight * (isOn ? 2.3 : 2.6)),
        height: box.maxHeight,
        padding: const EdgeInsets.all(7),
        decoration: BoxDecoration(
          color: BridgeLook.cream,
          borderRadius: BorderRadius.circular(26),
          border: Border.all(color: BridgeLook.seam, width: 3),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(17),
          child: ColoredBox(
            color: BridgeLook.space,
            child: SceneScreen(
              host: host,
              style: _label(15),
              whenOff: Stack(
                fit: StackFit.expand,
                children: [
                  IgnorePointer(
                    child: RepaintBoundary(
                      child: CustomPaint(painter: SpacePainter(time)),
                    ),
                  ),
                  if (sharers.isNotEmpty || !isInCall)
                    Center(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(12),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: BridgeLook.deck,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: BridgeLook.deskTop),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 10,
                            ),
                            child: sharers.isEmpty
                                ? Text(
                                    'You are in no call. Nobody hears you.',
                                    textAlign: TextAlign.center,
                                    style: _label(17),
                                  )
                                : SharerLines(
                                    host: host,
                                    sharers: sharers,
                                    style: _label(16),
                                  ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Someone at their desk, or a desk without anyone.
class _Station extends StatelessWidget {
  const _Station(
    SceneCaller this.caller, {
    required this.colour,
    required ValueNotifier<double> this.time,
    required this.scale,
  });

  const _Station.empty({required this.scale})
    : caller = null,
      colour = 0,
      time = null;

  final SceneCaller? caller;

  /// The place of the colour in [BridgeLook.crew].
  final int colour;
  final ValueNotifier<double>? time;
  final double scale;

  /// Of the desk that hides the lower part of a person.
  static const _hidden = 14.0;

  static double _personHeight(double scale) => 88 * scale;
  static double _deskHeight(BuildContext context) =>
      DeskPainter.lights + 3 + _grown(context, 29);

  static double heightIn(
    BuildContext context,
    double scale, {
    bool isEmpty = false,
  }) => (isEmpty ? 0 : _personHeight(scale) - _hidden) + _deskHeight(context);

  @override
  Widget build(BuildContext context) {
    final desk = _deskHeight(context);
    final person = _personHeight(scale);
    final caller = this.caller;
    return SizedBox(
      height: heightIn(context, scale, isEmpty: caller == null),
      child: Stack(
        alignment: Alignment.topCenter,
        children: [
          if (caller != null)
            ExcludeSemantics(
              child: CrewMember(
                userId: caller.id,
                colour: colour,
                scale: person / CrewMember.size.height,
                hasChair: caller.isMe,
              ),
            ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: desk,
            child: CustomPaint(
              painter: DeskPainter(
                isTalking: caller?.isTalking ?? false,
                isMine: caller?.isMe ?? false,
                time: time,
              ),
              child: caller == null
                  ? null
                  : Padding(
                      padding: const EdgeInsets.fromLTRB(
                        8,
                        DeskPainter.lights + 3,
                        8,
                        0,
                      ),
                      child: Center(
                        child: ShrinkingText(
                          caller.isMe ? 'You' : caller.name,
                          style: _label(17),
                        ),
                      ),
                    ),
            ),
          ),
          if (caller != null)
            Positioned(bottom: desk - 11, child: CallerSigns(caller)),
          if (caller?.isTalking ?? false)
            // Beside the head.
            Positioned(
              top: person * 0.12,
              child: Transform.translate(
                offset: Offset(-(person * 0.36 + 16), 0),
                child: const TalkingSign(
                  colour: BridgeLook.amber,
                  ink: BridgeLook.night,
                  size: 30,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The text channels, and the open one.
class _Log extends StatelessWidget {
  const _Log({
    required this.host,
    required this.channel,
    required this.onOpened,
    required this.onClosed,
  });

  final InterfaceHost host;

  /// Null while only the keys are shown.
  final Channel? channel;
  final VoidCallback onOpened;
  final VoidCallback onClosed;

  @override
  Widget build(BuildContext context) => SceneTheme(
    palette: BridgeLook.log,
    child: Material(
      color: BridgeLook.log.main,
      child: switch (channel) {
        null => ListView(
          padding: const EdgeInsets.all(8),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 4, 6, 8),
              child: Text('Log', style: _label(20)),
            ),
            for (final one in textChannels(host.session))
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: _LogKey(
                  one,
                  isOpen: false,
                  onTap: () {
                    host.open(one);
                    onOpened();
                  },
                ),
              ),
          ],
        ),
        final channel => LayoutBuilder(
          builder: (context, box) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // In a low window the messages need the height, and "Close" leads to them all.
              if (box.maxHeight > _grown(context, 330))
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
                  child: _LogKeys(host: host, openId: channel.id),
                ),
              Expanded(
                child: SceneChannel(
                  host: host,
                  channel: channel,
                  onClose: onClosed,
                ),
              ),
            ],
          ),
        ),
      },
    ),
  );
}

class _LogKeys extends StatelessWidget {
  const _LogKeys({required this.host, this.openId});

  final InterfaceHost host;
  final String? openId;

  @override
  Widget build(BuildContext context) => TextChannelKeys(
    host: host,
    most: 6,
    style: _label(15),
    padding: 24,
    builder: (channel, onTap) =>
        _LogKey(channel, isOpen: channel.id == openId, onTap: onTap),
  );
}

class _LogKey extends StatelessWidget {
  const _LogKey(this.channel, {required this.isOpen, required this.onTap});

  final Channel channel;
  final bool isOpen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isFresh = channel.unread > 0;
    return Semantics(
      button: true,
      selected: isOpen,
      child: Material(
        color: isFresh ? BridgeLook.amber : BridgeLook.log.list,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: isOpen
              ? const BorderSide(color: BridgeLook.ink, width: 2)
              : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: Theme.of(context).platform == TargetPlatform.android
                  ? 48
                  : 34,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              child: Center(
                heightFactor: 1,
                child: ChannelName(
                  channel,
                  style: _label(
                    15,
                    isFresh ? BridgeLook.night : BridgeLook.ink,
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

/// The bridge in small, for the settings.
class BridgePicture extends StatelessWidget {
  const BridgePicture({super.key});

  static final _shapes = [
    Shape.fill('M0 0H200V110H0Z', BridgeLook.wallLow, fade: BridgeLook.wall),
    Shape.fill('M0 74H200V110H0Z', BridgeLook.floor),
    Shape.fill(
      'M52 8H148Q156 8 156 16V56Q156 64 148 64H52Q44 64 44 56V16Q44 8 52 8Z',
      BridgeLook.cream,
    ),
    Shape.fill(
      'M54 12H146Q152 12 152 18V54Q152 60 146 60H54Q48 60 48 54V18Q48 12 54 12Z',
      BridgeLook.space,
    ),
    Shape.circle(124, 44, 11, BridgeLook.planet),
    Shape.line('M108 48Q124 48 141 37', BridgeLook.cream, 1.6),
    for (final (x, y) in const [
      (60.0, 24.0),
      (74.0, 40.0),
      (90.0, 20.0),
      (100.0, 50.0),
      (112.0, 24.0),
      (140.0, 20.0),
      (66.0, 52.0),
    ])
      Shape.circle(x, y, 1.2, BridgeLook.ink),
    for (final (x, colour) in [
      (22.0, BridgeLook.crew[1]),
      (74.0, BridgeLook.crew[2]),
      (126.0, BridgeLook.crew[0]),
      (178.0, BridgeLook.crew[3]),
    ]) ...[
      Shape.circle(x, 78, 11, colour),
      Shape.circle(x - 4, 77, 2.4, BridgeLook.night),
      Shape.circle(x + 4, 77, 2.4, BridgeLook.night),
      Shape.fill(
        'M${x - 19} 88H${x + 19}L${x + 22} 106H${x - 22}Z',
        BridgeLook.desk,
      ),
      Shape.fill(
        'M${x - 19} 88H${x + 19}L${x + 20} 93H${x - 20}Z',
        BridgeLook.deskTop,
      ),
      Shape.circle(x, 98, 2, BridgeLook.mint),
    ],
  ];

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.cover,
    child: Drawing(_shapes, size: const Size(200, 110)),
  );
}
