import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../theme/reading.dart';
import '../title_trims.dart';
import '../../api/models.dart';
import '../../recording/recording_parts.dart';
import '../../screens/menu_parts.dart';
import '../../theme/backdrop.dart';
import '../app_interface.dart';
import '../call_dock.dart';
import '../interface_host.dart';
import '../shrinking_text.dart';
import '../scene_channel.dart';
import '../scene_fonts.dart';
import '../scene_motion.dart';
import '../scene_pages.dart';
import '../scene_people.dart';
import '../scene_rooms.dart';
import '../scene_theme.dart';
import '../text_channels.dart';
import 'campfire_drawing.dart';
import 'campfire_look.dart';

final campfireInterface = AppInterface(
  id: 'campfire',
  name: 'Campfire',
  about: 'Your call sits around a fire. The fire leans to whoever talks.',
  picture: (_) => const CampfirePicture(),
  build: (_, host) => SceneFonts(
    fonts: const [SceneFont.grandstander],
    child: CampfireInterface(host: host),
  ),
  phone: PhoneInterface(
    build: (_, host) => SceneFonts(
      fonts: const [SceneFont.grandstander],
      child: CampfireInterface(host: host, isPhone: true),
    ),
    call: (_) => CampfireLook.night,
    page: (_) => CampfireLook.night,
  ),
  pages: CampfireLook.pages.of,
  trim: campfireTrim,
  fonts: const [SceneFont.grandstander],
);

/// The app as a night outside: the people in the call sit around the fire, the other voice
/// channels are fires far away, and text channels are lanterns.
class CampfireInterface extends StatefulWidget {
  const CampfireInterface({
    super.key,
    required this.host,
    this.isPhone = false,
  });

  final InterfaceHost host;

  /// Then the call and the letters are not on it, because the app shows those itself.
  final bool isPhone;

  @override
  State<CampfireInterface> createState() => _CampfireInterfaceState();
}

class _CampfireInterfaceState extends State<CampfireInterface> {
  final _places = Places();
  bool _isLetterOpen = true;

  InterfaceHost get host => widget.host;

  void _pick(Channel channel) {
    final isOpen = _isLetterOpen && channel.id == host.textChannel?.id;
    setState(() => _isLetterOpen = !isOpen);
    if (!isOpen) host.open(channel);
  }

  @override
  Widget build(BuildContext context) => SceneTheme(
    palette: CampfireLook.night,
    style: CampfireLook.label.copyWith(fontSize: 16),
    child: ListenableBuilder(
      listenable: Listenable.merge([host.session.talking, host.recordings]),
      builder: (context, _) => widget.isPhone
          ? LayoutBuilder(builder: _small)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: LayoutBuilder(builder: _night)),
                CallDock(
                  host: host,
                  leaveWord: 'Leave the fire',
                  style: CampfireLook.label,
                ),
              ],
            ),
    ),
  );

  /// For a phone: the lanterns, the fire, and the other fires below it, in one scroll.
  Widget _small(BuildContext context, BoxConstraints box) {
    final call = host.session.callChannel;
    final text = max(1.0, ReadingScope.room(context));
    final rooms = [
      for (final room in host.session.voiceChannels)
        if (room.id != call?.id) room,
    ];
    // The first of the other fires show, so that everyone sees that there are more.
    final below = min(rooms.length * 76 * text, box.maxHeight * 0.3);
    // Then the lanterns are only their names, so that the people show without scrolling.
    final isLow = box.maxHeight < 430;
    final height = max(
      isLow ? 210 + 60 * text : 300 + 150 * text,
      box.maxHeight - below,
    );
    return ColoredBox(
      color: CampfireLook.ground,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: height,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  IgnorePointer(
                    child: StillScene(
                      size: Size(box.maxWidth, height),
                      pixelRatio: MediaQuery.devicePixelRatioOf(context),
                      ground: CampfireLook.skyTop,
                      painter: NightPainter(isLit: call != null, beside: 0),
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 6, right: 10),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            if (isLow)
                              Expanded(
                                child: _slidingLanterns(text, isLow: true),
                              ),
                            _pages(),
                          ],
                        ),
                      ),
                      if (!isLow) _slidingLanterns(text, isLow: false),
                      const SizedBox(height: 8),
                      Expanded(child: _circle(call)),
                    ],
                  ),
                ],
              ),
            ),
            for (final room in rooms) _FireRow(host: host, room: room),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  /// All of them, those with something new first.
  Widget _slidingLanterns(double text, {required bool isLow}) {
    final all = textChannels(host.session);
    return SizedBox(
      height: isLow ? 24 + 24 * text : 84 + 40 * text,
      child: ListView(
        scrollDirection: Axis.horizontal,
        // Clear of the tree, which is as dark as the names.
        padding: EdgeInsets.only(
          left: MediaQuery.widthOf(context) * 0.1,
          right: 8,
        ),
        children: [
          for (final channel in [
            ...all.where((one) => one.unread > 0),
            ...all.where((one) => one.unread == 0),
          ])
            ConstrainedBox(
              constraints: BoxConstraints(
                minWidth: isLow ? 48 : 108,
                maxWidth: 170 * text,
              ),
              child: _LanternOf(
                channel,
                isOpen: false,
                hasLantern: !isLow,
                onTap: () => host.open(channel),
              ),
            ),
        ],
      ),
    );
  }

  Widget _pages() => ScenePages(
    host: host,
    colour: CampfireLook.ink,
    style: CampfireLook.label.copyWith(fontSize: 16),
  );

  Widget _night(BuildContext context, BoxConstraints box) {
    final channel = _isLetterOpen ? host.textChannel : null;
    final letter = channel == null
        ? 0.0
        : (box.maxWidth * 0.27).clamp(320.0, 600.0);
    final call = host.session.callChannel;
    // A small window needs the height for the people.
    final isLow = box.maxHeight < 560;
    // Then the fires far away stand on the hills behind the big one.
    final isTall = box.maxHeight > 640 * max(1, ReadingScope.room(context));
    // Many warnings about the call can take the room of the fires far away.
    final isTiny = box.maxHeight < 420 * max(1, ReadingScope.room(context));
    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(
          color: CampfireLook.skyTop,
          child: IgnorePointer(
            child: StillScene(
              size: box.biggest,
              pixelRatio: MediaQuery.devicePixelRatioOf(context),
              ground: CampfireLook.skyTop,
              painter: NightPainter(isLit: call != null, beside: letter),
            ),
          ),
        ),
        Positioned.fill(
          right: letter,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _branch(context, isLow: isLow, isTiny: isTiny),
              if (isTall) ...[
                Expanded(
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: _FarFires(host: host, isTiny: false),
                  ),
                ),
                SizedBox(height: box.maxHeight * 0.5, child: _circle(call)),
              ] else ...[
                _FarFires(host: host, isTiny: isTiny, scale: 0.7),
                Expanded(child: _circle(call)),
              ],
            ],
          ),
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
    );
  }

  /// The name of the server, and the lanterns.
  Widget _branch(
    BuildContext context, {
    required bool isLow,
    required bool isTiny,
  }) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 6, 12, 0),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        SizedBox(
          width: 170,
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
                    style: CampfireLook.title.copyWith(fontSize: 26),
                  ),
                ),
              _pages(),
            ],
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              final all = textChannels(host.session);
              const width = 116.0;
              final fits = max(1, box.maxWidth ~/ width);
              final most = min(8, fits);
              final hasMore = all.length > most;
              final openId = host.textChannel?.id;
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final channel in firstChannels(
                    all,
                    hasMore && most == fits ? max(1, most - 1) : most,
                    openId,
                  ))
                    SizedBox(
                      width: width,
                      child: _LanternOf(
                        channel,
                        isOpen: _isLetterOpen && channel.id == openId,
                        hasLantern: !isLow,
                        onTap: () => _pick(channel),
                      ),
                    ),
                  if (hasMore)
                    Flexible(
                      child: AllChannels(
                        host: host,
                        onOpened: () => setState(() => _isLetterOpen = true),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    ),
  );

  Widget _letter(Channel channel) => Padding(
    padding: const EdgeInsets.fromLTRB(0, 14, 16, 14),
    child: Material(
      color: CampfireLook.night.main,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: CampfireLook.lamp, width: 3),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: SceneTheme(
          palette: CampfireLook.night,
          child: SceneChannel(
            host: host,
            channel: channel,
            onClose: () => setState(() => _isLetterOpen = false),
          ),
        ),
      ),
    ),
  );

  Widget _circle(Channel? call) {
    final all = [
      if (call != null)
        for (final caller in sceneCallers(host, call))
          if (!caller.isMe) caller,
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: LayoutBuilder(
        builder: (context, box) {
          final fire = min(box.maxWidth * 0.26, box.maxHeight * 0.72);
          final side = (box.maxWidth - fire) / 2;
          // Three on each side, and more only behind them.
          final front = (side / (widget.isPhone ? 58 : 112)).floor().clamp(
            1,
            3,
          );
          final hasBack =
              all.length > front * 2 &&
              box.maxHeight > (widget.isPhone ? 280 : 360);
          final back = hasBack ? (side / 96).floor().clamp(1, 5) : 0;
          final room = (front + back) * 2;
          final hasMore = all.length > room;
          final shown = _places.pick(all, room);
          final sitting = min(shown.length, front * 2);
          final colours = coloursOf([
            for (final caller in all) caller.id,
          ], CampfireLook.cloaks.length);
          Widget seats(
            int from,
            int to, {
            required bool isLeft,
            required int most,
          }) => _Seats(
            host: host,
            most: most,
            callers: shown.sublist(
              min(from, shown.length),
              min(to, shown.length),
            ),
            colours: colours,
            isLeft: isLeft,
          );
          // Left and right fill up by turns.
          final left = (sitting + 1) ~/ 2;
          final behind = shown.length - sitting;
          final behindLeft = sitting + (behind + 1) ~/ 2;
          Widget half({required bool isLeft}) => SizedBox(
            width: side,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (hasBack)
                  Expanded(
                    flex: 2,
                    child: isLeft
                        ? seats(
                            sitting,
                            behindLeft,
                            isLeft: true,
                            most: behindLeft - sitting,
                          )
                        : seats(
                            behindLeft,
                            shown.length,
                            isLeft: false,
                            most: behindLeft - sitting,
                          ),
                  ),
                Expanded(
                  flex: 3,
                  child: isLeft
                      ? seats(0, left, isLeft: true, most: left)
                      : seats(left, sitting, isLeft: false, most: left),
                ),
              ],
            ),
          );
          final talkers = [
            for (final (index, caller) in shown.indexed)
              if (caller.isTalking)
                index < left || index >= sitting && index < behindLeft,
          ];
          final more = hasMore ? all.length - shown.length : 0;
          final circle = Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              half(isLeft: true),
              SizedBox(
                width: fire,
                child: _FirePlace(
                  host: host,
                  call: call,
                  isAlone: all.isEmpty,
                  more: more,
                  hasWords: !widget.isPhone,
                  // Straight with several, so that it says nothing wrong.
                  lean: talkers.length != 1
                      ? 0
                      : talkers.single
                      ? -1
                      : 1,
                ),
              ),
              half(isLeft: false),
            ],
          );
          if (!widget.isPhone) return circle;
          // A phone is too narrow for words between the people.
          return Column(
            children: [
              Expanded(child: circle),
              const SizedBox(height: 4),
              _FireWords(
                host: host,
                call: call,
                isAlone: all.isEmpty,
                more: more,
              ),
              const SizedBox(height: 8),
            ],
          );
        },
      ),
    );
  }
}

class _LanternOf extends StatelessWidget {
  const _LanternOf(
    this.channel, {
    required this.isOpen,
    required this.hasLantern,
    required this.onTap,
  });

  final Channel channel;
  final bool isOpen;

  /// Whether there is room for the lantern, and not only for its name.
  final bool hasLantern;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isFresh = channel.unread > 0;
    return Semantics(
      button: true,
      expanded: isOpen,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Column(
            children: [
              if (hasLantern) Lantern(isFresh: isFresh, isOpen: isOpen),
              Container(
                margin: EdgeInsets.symmetric(
                  horizontal: 3,
                  vertical: hasLantern ? 0 : 6,
                ),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(
                  color: isOpen ? CampfireLook.ink : CampfireLook.plate,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: ChannelName(
                  channel,
                  style: CampfireLook.label.copyWith(
                    fontSize: 16,
                    color: isOpen
                        ? CampfireLook.face
                        : isFresh
                        ? CampfireLook.glassLit
                        : CampfireLook.ink,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The voice channels that this person is not in.
class _FarFires extends StatelessWidget {
  const _FarFires({required this.host, required this.isTiny, this.scale = 1});

  final InterfaceHost host;

  /// Of the fires, and not of the words.
  final double scale;

  /// Whether there is only room for the menu.
  final bool isTiny;

  static const _most = 5;

  @override
  Widget build(BuildContext context) {
    final session = host.session;
    final all = [
      for (final room in session.voiceChannels)
        if (room.id != session.callChannel?.id) room,
    ];
    if (isTiny) {
      return all.isEmpty
          ? const SizedBox.shrink()
          : Center(
              child: _MoreFires(host: host, rooms: all),
            );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 12, 0),
      child: LayoutBuilder(
        builder: (context, box) {
          final width = 196.0 * max(1, ReadingScope.room(context, 0.85));
          final fits = max(1, box.maxWidth ~/ width);
          final hasMore = all.length > min(_most, fits);
          final count = min(_most, hasMore ? max(1, fits - 1) : fits);
          return Row(
            // All fires stand on one line.
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (final room in _nearest(all, count))
                SizedBox(
                  key: ValueKey(room.id),
                  width: width,
                  child: _FarFireOf(host: host, room: room, scale: scale),
                ),
              if (hasMore)
                Flexible(
                  child: _MoreFires(host: host, rooms: all),
                ),
            ],
          );
        },
      ),
    );
  }

  /// Fires with someone at them get a place first. All stay in their order.
  List<Channel> _nearest(List<Channel> all, int count) {
    if (all.length <= count) return all;
    bool isLit(Channel room) => host.session.callers(room.id).isNotEmpty;
    final first = [
      ...all.where(isLit),
      ...all.where((room) => !isLit(room)),
    ].take(count).toSet();
    return [
      for (final room in all)
        if (first.contains(room)) room,
    ];
  }
}

class _FarFireOf extends StatelessWidget {
  const _FarFireOf({
    required this.host,
    required this.room,
    required this.scale,
  });

  final double scale;

  final InterfaceHost host;
  final Channel room;

  @override
  Widget build(BuildContext context) {
    final callers = sceneCallers(host, room);
    final recorders = recordersInWords(host, room, callers);
    final plate = Container(
      margin: const EdgeInsets.symmetric(horizontal: 4),
      padding: const EdgeInsets.fromLTRB(10, 6, 8, 8),
      decoration: BoxDecoration(
        color: CampfireLook.plate.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Tooltip(
            message: room.name,
            excludeFromSemantics: true,
            child: Text(
              room.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: CampfireLook.title.copyWith(fontSize: 18),
            ),
          ),
          Tooltip(
            message: [for (final caller in callers) caller.inWords].join('\n'),
            excludeFromSemantics: true,
            child: Text(
              callers.isEmpty ? 'No fire yet' : countInWords(host, room),
              maxLines: 1,
              style: CampfireLook.label.copyWith(fontSize: 15),
            ),
          ),
          if (recorders != null)
            Tooltip(
              message: recorders,
              excludeFromSemantics: true,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 5,
                children: [
                  const Icon(recordingIcon, size: 16, color: CampfireLook.gold),
                  Expanded(
                    child: Text(
                      recorders,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: CampfireLook.label.copyWith(fontSize: 14),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 5),
          _WayIn(host: host, room: room, height: 34),
        ],
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        plate,
        Center(
          child: ExcludeSemantics(
            child: FarFire(isLit: callers.isNotEmpty, scale: scale),
          ),
        ),
      ],
    );
  }
}

/// A voice channel on a phone: its fire, who is there and the way in, in one line.
class _FireRow extends StatelessWidget {
  const _FireRow({required this.host, required this.room});

  final InterfaceHost host;
  final Channel room;

  @override
  Widget build(BuildContext context) {
    final callers = sceneCallers(host, room);
    final recorders = recordersInWords(host, room, callers);
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      padding: const EdgeInsets.fromLTRB(6, 8, 10, 8),
      decoration: BoxDecoration(
        color: CampfireLook.plate,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Row(
          spacing: 8,
          children: [
            ExcludeSemantics(
              child: FarFire(isLit: callers.isNotEmpty, scale: 0.7),
            ),
            Expanded(
              // The usual page of the channel, without joining it.
              child: MergeSemantics(
                child: Semantics(
                  button: true,
                  child: InkWell(
                    onTap: () => host.open(room),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          room.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: CampfireLook.title.copyWith(fontSize: 18),
                        ),
                        Text(
                          callers.isEmpty
                              ? 'No fire yet'
                              : countInWords(host, room),
                          style: CampfireLook.label.copyWith(fontSize: 15),
                        ),
                        if (recorders != null)
                          Text.rich(
                            TextSpan(
                              children: [
                                const WidgetSpan(
                                  alignment: PlaceholderAlignment.middle,
                                  child: Icon(
                                    recordingIcon,
                                    size: 16,
                                    color: CampfireLook.gold,
                                  ),
                                ),
                                TextSpan(text: ' $recorders'),
                              ],
                            ),
                            style: CampfireLook.label.copyWith(fontSize: 14),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.sizeOf(context).width / 2,
              ),
              child: _WayIn(host: host, room: room, height: 48),
            ),
          ],
        ),
      ),
    );
  }
}

/// The button to a fire.
class _WayIn extends StatelessWidget {
  const _WayIn({required this.host, required this.room, required this.height});

  final InterfaceHost host;
  final Channel room;
  final double height;

  @override
  Widget build(BuildContext context) {
    final door = RoomDoor.of(host, room);
    final isGold = door == RoomDoor.canJoin;
    return FilledButton(
      style: FilledButton.styleFrom(
        backgroundColor: isGold ? CampfireLook.gold : CampfireLook.lamp,
        foregroundColor: isGold ? CampfireLook.face : CampfireLook.ink,
        disabledBackgroundColor: CampfireLook.lamp,
        disabledForegroundColor: CampfireLook.ink,
        minimumSize: Size(48, height),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: const StadiumBorder(),
      ),
      onPressed: door.actionOn(host, room),
      child: Text(
        switch (door) {
          RoomDoor.joining => 'Walking…',
          RoomDoor.inside => 'You are here',
          RoomDoor.canJoin => 'Walk over',
          RoomDoor.shut => 'Look',
        },
        semanticsLabel: door.spoken(room),
        style: CampfireLook.label.copyWith(
          fontSize: 16,
          color: isGold ? CampfireLook.face : CampfireLook.ink,
        ),
      ),
    );
  }
}

/// A menu with every other voice channel. It opens their usual page, which joins nothing by
/// itself and says who records.
class _MoreFires extends StatelessWidget {
  const _MoreFires({required this.host, required this.rooms});

  final InterfaceHost host;
  final List<Channel> rooms;

  @override
  Widget build(BuildContext context) => MenuAnchor(
    menuChildren: [
      for (final room in rooms)
        MenuRow(
          icon: Icons.local_fire_department_outlined,
          text: '${room.name}, ${countInWords(host, room).toLowerCase()}',
          onPressed: () => host.open(room),
        ),
    ],
    builder: (context, menu, _) => TextButton(
      style: TextButton.styleFrom(
        backgroundColor: CampfireLook.plate,
        foregroundColor: CampfireLook.ink,
      ),
      onPressed: () => menu.isOpen ? menu.close() : menu.open(),
      child: Text(
        'All ${rooms.length} fires',
        style: CampfireLook.label.copyWith(fontSize: 16),
      ),
    ),
  );
}

/// The fire in the middle, with the name of the channel of the call above it.
class _FirePlace extends StatelessWidget {
  const _FirePlace({
    required this.host,
    required this.call,
    required this.isAlone,
    required this.more,
    required this.hasWords,
    required this.lean,
  });

  final bool hasWords;

  final InterfaceHost host;
  final Channel? call;
  final bool isAlone;

  /// How many people have no place.
  final int more;

  /// To the left with -1, and to the right with 1.
  final int lean;

  @override
  Widget build(BuildContext context) {
    final call = this.call;
    final isLively =
        call != null &&
        host.session
            .callers(call.id)
            .keys
            .any((id) => host.session.isTalkingIn(call.id, id));
    final isStill = MediaQuery.disableAnimationsOf(context);
    final words = _FireWords(
      host: host,
      call: call,
      isAlone: isAlone,
      more: more,
    );
    return LayoutBuilder(
      builder: (context, box) => Column(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          // The words come first where there is not room for both.
          if (box.maxHeight > (hasWords ? 200 : 60))
            Expanded(
              child: IgnorePointer(
                child: ExcludeSemantics(
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: AnimatedRotation(
                      turns: lean * 9 / 360,
                      alignment: const Alignment(0, 0.72),
                      duration: isStill
                          ? Duration.zero
                          : const Duration(milliseconds: 400),
                      child: AspectRatio(
                        aspectRatio: FirePainter.size.aspectRatio,
                        child: SceneMotion(
                          isLively: isLively,
                          builder: (_, time) => RepaintBoundary(
                            child: CustomPaint(
                              painter: FirePainter(
                                time: time,
                                isLit: call != null,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (hasWords)
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: box.maxHeight > 200
                    ? box.maxHeight * 0.5
                    : max(0, box.maxHeight - 6),
              ),
              child: SingleChildScrollView(child: words),
            ),
          if (box.maxHeight >= 6) const SizedBox(height: 6),
        ],
      ),
    );
  }
}

/// Which fire this is, who records at it, and how many have no place.
class _FireWords extends StatelessWidget {
  const _FireWords({
    required this.host,
    required this.call,
    required this.isAlone,
    required this.more,
  });

  final InterfaceHost host;
  final Channel? call;
  final bool isAlone;
  final int more;

  @override
  Widget build(BuildContext context) {
    final call = this.call;
    final recorders = call == null
        ? null
        : recordersInWords(host, call, sceneCallers(host, call));
    return Column(
      children: [
        _Plate(
          child: Column(
            children: [
              Text(
                call?.name ?? 'Out in the dark',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: CampfireLook.title.copyWith(fontSize: 19),
              ),
              if (call == null)
                const Text('Walk over to a fire.', textAlign: TextAlign.center)
              else if (isAlone)
                const Text(
                  'Nobody else is here yet.',
                  textAlign: TextAlign.center,
                ),
              if (recorders != null)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 5,
                  children: [
                    const Icon(
                      recordingIcon,
                      size: 16,
                      color: CampfireLook.gold,
                    ),
                    Flexible(
                      child: Text(
                        recorders,
                        style: CampfireLook.label.copyWith(fontSize: 14),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
        if (more > 0)
          TextButton(
            onPressed: host.openCall,
            child: Text(
              'and $more more',
              style: CampfireLook.label.copyWith(fontSize: 16),
            ),
          ),
      ],
    );
  }
}

/// Keeps words readable in the light of the fire.
class _Plate extends StatelessWidget {
  const _Plate({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: CampfireLook.plate,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      child: child,
    ),
  );
}

/// People beside each other on one side of the fire.
class _Seats extends StatelessWidget {
  const _Seats({
    required this.host,
    required this.callers,
    required this.most,
    required this.colours,
    required this.isLeft,
  });

  final InterfaceHost host;
  final List<SceneCaller> callers;

  /// How many sit on the fuller side of this row, so that all are equally large.
  final int most;
  final Map<String, int> colours;
  final bool isLeft;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      if (callers.isEmpty) return const SizedBox.shrink();
      // Below the figures: the log they sit on, and their names.
      final words = 42 * ReadingScope.room(context);
      final width = min(box.maxWidth / most, max(230.0, box.maxHeight * 0.4));
      final scale = min(
        (width - 6) / Camper.size.width,
        max(0.2, (box.maxHeight - words - 12) / Camper.size.height),
      );
      return Stack(
        alignment: Alignment.bottomCenter,
        children: [
          Positioned(
            bottom: words - 14,
            width: width * callers.length,
            height: 26,
            child: const IgnorePointer(
              child: CustomPaint(painter: LogPainter()),
            ),
          ),
          Row(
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
                    // Large text and warnings can leave less than the names need.
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.bottomCenter,
                      child: SizedBox(
                        width: width,
                        child: _Sitting(
                          caller,
                          colour: colours[caller.id]!,
                          isLeft: isLeft,
                          scale: scale,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      );
    },
  );
}

class _Sitting extends StatelessWidget {
  const _Sitting(
    this.caller, {
    required this.colour,
    required this.isLeft,
    required this.scale,
  });

  final SceneCaller caller;
  final int colour;
  final bool isLeft;
  final double scale;

  @override
  Widget build(BuildContext context) {
    // Whoever is quieter for this person sits further back.
    final near = 0.7 + 0.15 * caller.volume.clamp(0, 2);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: Camper.size.height * scale,
          child: Stack(
            alignment: Alignment.bottomCenter,
            clipBehavior: Clip.none,
            children: [
              ExcludeSemantics(
                child: Camper(
                  colour: colour,
                  isTalking: caller.isTalking,
                  isLeft: isLeft,
                  scale: scale * near,
                ),
              ),
              Positioned(bottom: 4, child: CallerSigns(caller)),
              if (caller.isTalking)
                Positioned(
                  // Above the head of a small one, so that its face shows.
                  top:
                      Camper.size.height * scale * (1 - near) -
                      (scale < 0.6 ? 18 : 0),
                  right: -8,
                  child: const TalkingSign(
                    colour: CampfireLook.gold,
                    ink: CampfireLook.face,
                  ),
                ),
            ],
          ),
        ),
        SizedBox(height: 15 * ReadingScope.room(context)),
        _Plate(
          child: ShrinkingText(
            caller.volume == 1
                ? caller.name
                : '${caller.name}, ${(caller.volume * 100).round()}%',
            style: CampfireLook.label.copyWith(fontSize: 15),
          ),
        ),
      ],
    );
  }
}
