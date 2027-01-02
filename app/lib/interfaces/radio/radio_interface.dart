import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../theme/reading.dart';
import '../title_trims.dart';
import '../../api/models.dart';
import '../../quick_switcher/call_spots.dart';
import '../../recording/recording_parts.dart';
import '../../screens/call_bar.dart';
import '../../state/closed.dart';
import '../app_interface.dart';
import '../interface_host.dart';
import '../scene_channel.dart';
import '../scene_fonts.dart';
import '../scene_pages.dart';
import '../scene_people.dart';
import '../scene_rooms.dart';
import '../scene_theme.dart';
import '../text_channels.dart';
import 'radio_drawing.dart';
import 'radio_look.dart';
import 'tuning_dial.dart';

final radioInterface = AppInterface(
  id: 'radio',
  name: 'Old radio',
  about: 'Turn the needle to look into rooms. People glow as they talk.',
  picture: (_) => const RadioPicture(),
  build: (_, host) => _withFonts(RadioInterface(host: host)),
  phone: PhoneInterface(
    build: (_, host) => _withFonts(RadioInterface(host: host, isPhone: true)),
    call: (_) => RadioLook.plate,
    page: (_) => RadioLook.paper,
  ),
  pages: RadioLook.pages.of,
  trim: radioTrim,
  fonts: const [SceneFont.limelight, SceneFont.josefinSans],
);

Widget _withFonts(Widget child) => SceneFonts(
  fonts: const [SceneFont.limelight, SceneFont.josefinSans],
  child: child,
);

/// The app as an old radio: rooms are stations on the dial, and each person in one is a
/// tube on top that glows while they talk.
///
/// The needle only looks. "Join" is the one way into a room, and it is the usual one.
class RadioInterface extends StatefulWidget {
  const RadioInterface({super.key, required this.host, this.isPhone = false});

  final InterfaceHost host;

  /// Then the call and the messages are not on it, because the app shows those itself.
  final bool isPhone;

  @override
  State<RadioInterface> createState() => _RadioInterfaceState();
}

class _RadioInterfaceState extends State<RadioInterface> {
  /// The room that the needle stands on, so that it stays there when rooms come and go.
  String? _roomId;

  /// Where the needle is while it is on its way between two rooms.
  double? _between;

  /// The call of the last build, whose room the needle goes to when it changes.
  String? _callId;

  final _places = Places();

  InterfaceHost get host => widget.host;

  @override
  void initState() {
    super.initState();
    _callId = _roomId = host.session.callChannel?.id;
  }

  void _turn(List<Channel> rooms, double at) => setState(() {
    _between = at;
    _roomId = rooms[at.round()].id;
  });

  void _letGo() => setState(() => _between = null);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([host.session.talking, host.recordings]),
    builder: (context, _) {
      final session = host.session;
      final callId = session.callChannel?.id;
      if (callId != _callId) {
        _callId = callId;
        if (callId != null) {
          _roomId = callId;
          _between = null;
        }
      }
      final rooms = session.voiceChannels;
      var index = rooms.indexWhere((room) => room.id == _roomId);
      if (index < 0) index = 0;
      final room = rooms.isEmpty ? null : rooms[index];
      final at = (_between ?? index.toDouble()).clamp(
        0.0,
        max(0, rooms.length - 1).toDouble(),
      );
      return Theme(
        data: SceneTheme.themeIn(context, RadioLook.plate),
        child: DefaultTextStyle(
          style: RadioLook.label.copyWith(fontSize: 17, color: RadioLook.cream),
          child: LayoutBuilder(
            builder: (context, box) => widget.isPhone
                ? _small(box, rooms, room, at)
                : _radio(context, box, rooms, room, at),
          ),
        ),
      );
    },
  );

  Widget _radio(
    BuildContext context,
    BoxConstraints box,
    List<Channel> rooms,
    Channel? room,
    double at,
  ) {
    // On a huge screen it stands in the middle of its shelf, no larger than it is useful.
    final width = min(box.maxWidth - 40, 1800.0);
    final height = min(box.maxHeight, 1040.0);
    // Two warnings above it can take half of a small window. The keys need the room then.
    final tubes = (height * 0.34 - 82).clamp(
      height < 440 ? 94.0 : 120.0,
      250.0,
    );
    final left = (box.maxWidth - width) / 2;
    final above = (box.maxHeight - height) * 0.7;
    final front = Rect.fromLTWH(
      left,
      above + tubes - 4,
      width,
      height - tubes + 4 - 12 - RadioCase.foot,
    );
    final sheet = (width * 0.26).clamp(300.0, 560.0);
    final speaker = (width * 0.22).clamp(270.0, 360.0);
    const gap = 20.0, inset = 24.0;
    return Stack(
      fit: StackFit.expand,
      children: [
        // Only a picture, below everything and out of the way of every click.
        IgnorePointer(
          child: RepaintBoundary(
            child: CustomPaint(
              painter: RadioCase(
                EdgeInsets.fromLTRB(
                  front.left,
                  front.top,
                  box.maxWidth - front.right,
                  box.maxHeight - front.bottom,
                ),
              ),
            ),
          ),
        ),
        Positioned(
          left: left + inset + speaker + gap,
          top: above,
          width: width - inset * 2 - speaker - gap,
          height: tubes,
          child: room == null ? const SizedBox.shrink() : _tubes(room, tubes),
        ),
        Positioned(
          left: left + inset,
          width: speaker,
          top: above + 14,
          height: tubes - 24,
          child: Align(alignment: Alignment.topLeft, child: _title()),
        ),
        Positioned.fromRect(
          rect: Rect.fromLTRB(
            front.left + inset,
            front.top + 34,
            front.right - inset,
            front.bottom - inset,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(width: speaker, child: _speaker()),
              const SizedBox(width: gap),
              Expanded(child: _front(context, rooms, room, at)),
              const SizedBox(width: gap),
              SizedBox(
                width: sheet,
                child: _Paper(host: host),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// For a phone: one thing below the other, and a key for each text channel in place of the
  /// paper.
  Widget _small(
    BoxConstraints box,
    List<Channel> rooms,
    Channel? room,
    double at,
  ) {
    // On a tablet it stands in the middle.
    final beside = max(8.0, (box.maxWidth - 640) / 2);
    final tubes = (box.maxHeight * 0.24).clamp(120.0, 180.0);
    final double dial = max(
      // Two rows of rooms, each with up to three lines.
      40 + 136 * ReadingScope.room(context),
      min(box.maxHeight * 0.32, 420.0),
    );
    const inset = 18.0, header = 52.0;
    return SingleChildScrollView(
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: box.maxHeight),
        child: Stack(
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: RadioCase(
                      EdgeInsets.fromLTRB(
                        beside,
                        header + tubes - 4,
                        beside,
                        12 + RadioCase.foot,
                      ),
                      corner: 32,
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                beside + inset,
                0,
                beside + inset,
                12 + RadioCase.foot + inset,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    height: header,
                    // The bar above says which server this is.
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: _pages(),
                    ),
                  ),
                  SizedBox(
                    height: tubes,
                    child: room == null ? null : _tubes(room, tubes, least: 74),
                  ),
                  const SizedBox(height: 38),
                  SizedBox(
                    height: dial,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: _dial(rooms, at),
                    ),
                  ),
                  const SizedBox(height: 30),
                  if (room != null)
                    Row(
                      spacing: 12,
                      children: [
                        Expanded(child: _about(room, isNarrow: true)),
                        _JoinKey(host: host, room: room, isNarrow: true),
                      ],
                    ),
                  const SizedBox(height: 22),
                  _TextKeys(host: host, most: 12, hasOpen: false),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The name of the server, and the way to the other pages.
  Widget _title() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Flexible(
        child: Semantics(
          header: true,
          child: Text(
            host.session.server?.name ?? '',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: RadioLook.title.copyWith(
              fontSize: 34,
              color: RadioLook.brass,
            ),
          ),
        ),
      ),
      _pages(),
    ],
  );

  Widget _pages() => ScenePages(
    host: host,
    colour: RadioLook.cream,
    style: RadioLook.label.copyWith(fontSize: 17),
  );

  Widget _dial(List<Channel> rooms, double at) => TuningDial(
    stations: [for (final room in rooms) _stationOf(room)],
    at: at,
    onTurned: (at) => _turn(rooms, at),
    onLetGo: _letGo,
  );

  /// The loudspeaker, and on it the app's own panel about the call.
  Widget _speaker() => Stack(
    fit: StackFit.expand,
    children: [
      const IgnorePointer(
        child: RepaintBoundary(child: CustomPaint(painter: RadioSpeaker())),
      ),
      Align(
        alignment: Alignment.bottomCenter,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: SingleChildScrollView(child: host.callBar(hasButtons: false)),
        ),
      ),
    ],
  );

  Widget _tubes(Channel room, double height, {double least = 112}) =>
      LayoutBuilder(
        builder: (context, box) {
          final all = sceneCallers(host, room);
          final fits = max(1, box.maxWidth ~/ least);
          final hasMore = all.length > fits;
          final shown = _places.pick(all, hasMore ? max(1, fits - 1) : fits);
          final width = (box.maxWidth / (shown.length + (hasMore ? 1 : 0)))
              .clamp(least, 150.0);
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final caller in shown)
                SizedBox(
                  key: ValueKey(caller.id),
                  width: width,
                  child: CallerFigure(
                    host: host,
                    caller: caller,
                    child: _PersonTube(
                      caller,
                      height: height,
                      isSmall: widget.isPhone,
                    ),
                  ),
                ),
              if (hasMore)
                SizedBox(
                  width: width,
                  child: Center(
                    child: TextButton(
                      onPressed: () => host.open(room),
                      child: Text(
                        'and ${all.length - shown.length} more',
                        textAlign: TextAlign.center,
                        style: RadioLook.label.copyWith(
                          fontSize: 17,
                          color: RadioLook.brass,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      );

  Widget _front(
    BuildContext context,
    List<Channel> rooms,
    Channel? room,
    double at,
  ) {
    final session = host.session;
    final call = session.callChannel;
    return LayoutBuilder(
      builder: (context, box) {
        final isNarrow = box.maxWidth < 480;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 22,
          children: [
            Expanded(
              child: Align(
                child: Container(
                  constraints: const BoxConstraints(maxHeight: 290),
                  padding: const EdgeInsets.all(16),
                  child: _dial(rooms, at),
                ),
              ),
            ),
            if (room != null)
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: max(110, box.maxHeight * 0.36),
                ),
                child: Row(
                  spacing: 16,
                  children: [
                    ExcludeSemantics(
                      child: TuningEye(
                        gap: (at - at.round()).abs() * 2,
                        size: isNarrow ? 64 : 110,
                      ),
                    ),
                    Expanded(
                      child: SingleChildScrollView(
                        child: _about(room, isNarrow: isNarrow),
                      ),
                    ),
                    _JoinKey(host: host, room: room, isNarrow: isNarrow),
                  ],
                ),
              ),
            if (call != null)
              CallSpot(
                child: _Keys(host: host, channel: call),
              ),
          ],
        );
      },
    );
  }

  Station _stationOf(Channel room) => (
    id: room.id,
    name: room.name,
    people: countInWords(host, room),
    isRecorded: host.session
        .callers(room.id)
        .values
        .any((caller) => caller.isRecording),
  );

  /// The room at the needle, and what someone should know before they join.
  Widget _about(Channel room, {required bool isNarrow}) {
    final session = host.session;
    final isMine = room.id == session.callChannel?.id;
    final callers = sceneCallers(host, room);
    final recorders = recordersInWords(host, room, callers);
    final names = [
      for (final caller in callers)
        if (!caller.isMe) caller.nameInWords,
    ];
    final call = session.callChannel;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        Tooltip(
          message: room.name,
          excludeFromSemantics: true,
          child: Text(
            room.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: RadioLook.title.copyWith(fontSize: isNarrow ? 22 : 27),
          ),
        ),
        if (recorders != null)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 6,
            children: [
              const Icon(recordingIcon, size: 18, color: RadioLook.brass),
              Expanded(child: Text(recorders)),
            ],
          ),
        if (!isMine)
          Text(switch (names.length) {
            0 => 'Nobody is in here.',
            > 4 => '${names.length} people are in here.',
            1 => '${names.single} is in here.',
            _ => '${namesInWords(names)} are in here.',
          })
        else if (names.isEmpty)
          const Text('Nobody else is in here yet.'),
        if (!isMine && call != null) Text('You are still in ${call.name}.'),
        if (RoomDoor.of(host, room) == RoomDoor.shut)
          const Text("You can't join here now."),
      ],
    );
  }
}

class _PersonTube extends StatelessWidget {
  const _PersonTube(this.caller, {required this.height, required this.isSmall});

  final SceneCaller caller;
  final double height;
  final bool isSmall;

  @override
  Widget build(BuildContext context) {
    final isTalking = caller.isTalking;
    final isQuiet =
        caller.isMutedByModerator ||
        caller.closed != Closed.nothing ||
        caller.isInMyCall && !caller.isMe && caller.volume == 0;
    return Stack(
      alignment: Alignment.bottomCenter,
      children: [
        ExcludeSemantics(
          child: Tube(
            height: height,
            glow: isTalking
                ? Glow.bright
                : isQuiet
                ? Glow.cold
                : caller.isInMyCall
                ? Glow.warm
                : Glow.low,
          ),
        ),
        Positioned(
          left: 4,
          right: 4,
          bottom: 2,
          child: Container(
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            decoration: BoxDecoration(
              color: RadioLook.socket,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              !caller.isMe
                  ? caller.name
                  : isSmall
                  ? 'You'
                  : '${caller.name} (you)',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: RadioLook.label.copyWith(
                fontSize: 16,
                color: RadioLook.cream,
              ),
            ),
          ),
        ),
        // On the glass, so that nobody takes it for the sign of the tube beside it.
        Positioned(
          left: 0,
          right: 0,
          bottom: 36,
          child: Center(child: CallerSigns(caller)),
        ),
        if (isTalking)
          const Positioned(
            top: 6,
            right: 4,
            child: TalkingSign(colour: RadioLook.brass, ink: RadioLook.hollow),
          ),
      ],
    );
  }
}

/// A key that goes down when pressed.
class _Key extends StatelessWidget {
  const _Key({
    required this.onTap,
    required this.colour,
    required this.child,
    this.ink = RadioLook.keyInk,
    this.isDown = false,
    this.padding = const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
  });

  final VoidCallback? onTap;
  final Color colour;
  final Color ink;
  final Widget child;

  /// Whether it stays down.
  final bool isDown;
  final EdgeInsets padding;

  static const _travel = 6.0;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: RadioLook.socket,
      borderRadius: BorderRadius.circular(9),
    ),
    padding: EdgeInsets.only(
      top: isDown ? _travel : 0,
      bottom: isDown ? 0 : _travel,
    ),
    child: FilledButton(
      style: FilledButton.styleFrom(
        backgroundColor: colour,
        foregroundColor: ink,
        disabledBackgroundColor: colour,
        disabledForegroundColor: ink,
        padding: padding,
        visualDensity: VisualDensity.standard,
        minimumSize: const Size(48, 40),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(8)),
        ),
      ),
      onPressed: onTap,
      child: child,
    ),
  );
}

class _JoinKey extends StatelessWidget {
  const _JoinKey({
    required this.host,
    required this.room,
    required this.isNarrow,
  });

  final InterfaceHost host;
  final Channel room;
  final bool isNarrow;

  @override
  Widget build(BuildContext context) {
    final door = RoomDoor.of(host, room);
    final (words, back) = switch (door) {
      RoomDoor.joining => ('Joining…', RadioLook.noJoin),
      RoomDoor.inside => ('On air', RadioLook.onAir),
      RoomDoor.canJoin => ('Join', RadioLook.join),
      RoomDoor.shut => ('Look', RadioLook.noJoin),
    };
    return SizedBox(
      width: isNarrow ? 104 : 168,
      child: _Key(
        onTap: door.actionOn(host, room),
        colour: back,
        ink: back == RadioLook.noJoin ? RadioLook.noJoinInk : RadioLook.hollow,
        isDown: door == RoomDoor.inside || door == RoomDoor.joining,
        padding: EdgeInsets.symmetric(
          horizontal: 6,
          vertical: isNarrow ? 18 : 30,
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            words,
            semanticsLabel: door.spoken(room),
            style: RadioLook.title.copyWith(fontSize: isNarrow ? 22 : 28),
          ),
        ),
      ),
    );
  }
}

/// The keys for the call, with the same words and limits as in the normal view.
class _Keys extends StatelessWidget {
  const _Keys({required this.host, required this.channel});

  final InterfaceHost host;
  final Channel channel;

  @override
  Widget build(BuildContext context) => Row(
    spacing: 10,
    children: [
      for (final control in callControls(host.call, host.session, channel))
        Expanded(
          child: _Key(
            onTap: control.onTap,
            colour: control.onTap == null
                ? RadioLook.noJoin
                : control.isOn
                ? RadioLook.keyDown
                : RadioLook.key,
            ink: control.onTap == null ? RadioLook.noJoinInk : RadioLook.keyInk,
            isDown: control.isOn,
            child: LayoutBuilder(
              builder: (context, box) => Flex(
                direction: box.maxWidth < 100 ? Axis.vertical : Axis.horizontal,
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                spacing: box.maxWidth < 100 ? 3 : 8,
                children: [
                  Icon(control.icon, size: 22),
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        control.text,
                        semanticsLabel: control.label,
                        style: RadioLook.label.copyWith(fontSize: 16),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
    ],
  );
}

/// The open text channel on a sheet of paper, and a key for each other one.
class _Paper extends StatelessWidget {
  const _Paper({required this.host});

  final InterfaceHost host;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: RadioLook.hollow,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: LayoutBuilder(
          builder: (context, box) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              Expanded(
                child: SceneTheme(
                  palette: RadioLook.paper,
                  child: Material(
                    color: RadioLook.paper.main,
                    borderRadius: BorderRadius.circular(4),
                    clipBehavior: Clip.antiAlias,
                    child: switch (host.textChannel) {
                      final channel? => SceneChannel(
                        host: host,
                        channel: channel,
                      ),
                      null => const Center(
                        child: Text('There is no text channel here.'),
                      ),
                    },
                  ),
                ),
              ),
              // Where warnings take the room, messages come before keys.
              _TextKeys(host: host, most: box.maxHeight < 260 ? 0 : 6),
            ],
          ),
        ),
      ),
    );
  }
}

/// A key for each text channel.
class _TextKeys extends StatelessWidget {
  const _TextKeys({
    required this.host,
    required this.most,
    this.hasOpen = true,
  });

  static TextStyle get _nameStyle =>
      RadioLook.label.copyWith(fontSize: 15, color: RadioLook.keyInk);

  final InterfaceHost host;
  final int most;

  /// Whether one of them is on screen, whose key stays down.
  final bool hasOpen;

  @override
  Widget build(BuildContext context) => TextChannelKeys(
    host: host,
    most: most,
    style: _nameStyle,
    padding: 16,
    builder: (channel, onTap) {
      final isOpen = hasOpen && channel.id == host.textChannel?.id;
      return _Key(
        onTap: onTap,
        isDown: isOpen,
        colour: isOpen
            ? const Color(0xFFFFFFFF)
            : channel.unread > 0
            ? RadioLook.keyDown
            : RadioLook.keyRead,
        child: ChannelName(channel, style: _nameStyle),
      );
    },
  );
}
