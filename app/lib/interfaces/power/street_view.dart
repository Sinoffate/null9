import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../api/models.dart';
import '../../recording/recording_parts.dart';
import '../../screens/menu_parts.dart';
import '../../state/closed.dart';
import '../../theme/backdrop.dart';
import '../../theme/reading.dart';
import '../interface_host.dart';
import '../scene_people.dart';
import '../scene_rooms.dart';
import 'power_drawing.dart';
import 'power_look.dart';
import 'power_people.dart';
import 'power_words.dart';

/// What lies outside the window.
class StreetView extends StatefulWidget {
  const StreetView({
    super.key,
    required this.host,
    required this.look,
    required this.places,
    required this.time,
    this.isPhone = false,
  });

  /// From here on, people have room beside the lines.
  static const besideWidth = 600.0;

  final InterfaceHost host;
  final StreetLook look;
  final Places places;

  /// Stands still while nobody talks.
  final ValueNotifier<double> time;

  /// Then the tags are narrower, nobody is in the glass, and fewer people stand on the street.
  final bool isPhone;

  @override
  State<StreetView> createState() => _StreetViewState();
}

class _StreetViewState extends State<StreetView> {
  String? _callId;

  /// The words over the street, for a moment after this person changed to another line.
  String? _caption;
  Timer? _captionEnd;

  InterfaceHost get host => widget.host;

  double get _tagWidth =>
      widget.isPhone ? 196 * ReadingScope.room(context).clamp(1, 1.3) : 250;

  @override
  void initState() {
    super.initState();
    _callId = host.session.callChannel?.id;
  }

  @override
  void didUpdateWidget(StreetView old) {
    super.didUpdateWidget(old);
    final id = host.session.callChannel?.id;
    if (id == _callId) return;
    _callId = id;
    _captionEnd?.cancel();
    _caption = null;
    if (id == null || MediaQuery.disableAnimationsOf(context)) return;
    _caption = PowerWords.captionOf(id);
    _captionEnd = Timer(PowerCaption.length, () {
      if (mounted) setState(() => _caption = null);
    });
  }

  @override
  void dispose() {
    _captionEnd?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ClipRect(
    child: LayoutBuilder(
      builder: (context, box) {
        final session = host.session;
        final scale = max(1.0, ReadingScope.room(context));
        final call = session.callChannel;
        final people = {
          for (final room in session.voiceChannels)
            room.id: sceneCallers(host, room),
        };
        // Then there is no room for people below the lines.
        final isBeside =
            call != null &&
            box.maxHeight < 480 * scale &&
            box.maxWidth >= StreetView.besideWidth;
        final lines = _lines(box, people, scale, isBeside: isBeside);
        final others = [
          if (call != null)
            for (final caller in people[call.id] ?? <SceneCaller>[])
              if (!caller.isMe) caller,
        ];
        // Nobody may miss a warning for the sake of a mood.
        final hasWarning = people.values.any(
          (callers) => callers.any((caller) => caller.mustShow),
        );
        final area = _area(box, lines, isBeside);
        final group = _Group.of(
          widget.places,
          others,
          area,
          // For a name with a sign.
          least: widget.isPhone ? 118 * max(1, scale / 1.5) : 96,
        );
        final mine = lines.shown.indexWhere((line) => line.room.id == call?.id);
        return Stack(
          fit: StackFit.expand,
          children: [
            IgnorePointer(
              child: StillScene(
                size: box.biggest,
                pixelRatio: MediaQuery.devicePixelRatioOf(context),
                ground: widget.look.sky.first,
                painter: StreetPainter(widget.look),
              ),
            ),
            IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: WiresPainter(
                    look: widget.look,
                    wires: [for (final line in lines.shown) line.wire],
                    mine: mine,
                    heads: group.heads,
                  ),
                ),
              ),
            ),
            if (!isBeside && !widget.isPhone) _reflection(box),
            if (mine >= 0) ..._waves(box, lines.shown[mine].wire, group),
            if (call == null || others.isEmpty)
              Positioned.fromRect(
                rect: area,
                child: _Nobody(
                  words: session.voiceChannels.isEmpty
                      ? 'There is no voice channel here.'
                      : call == null
                      ? 'Pick a line to connect.'
                      : 'Nobody else is here yet.',
                ),
              )
            else
              ...group.build(context, host, widget.look, widget.time),
            for (final line in lines.shown)
              Positioned(
                left: 14,
                right: isBeside ? null : 14,
                top: line.top,
                height: line.height,
                child: _LineOf(
                  host: host,
                  room: line.room,
                  callers: people[line.room.id]!,
                  hasNames: !isBeside,
                  tagWidth: _tagWidth,
                ),
              ),
            if (lines.hasMore)
              Positioned(
                left: 14,
                top: lines.height - (_menuHeight - 4) * scale,
                height: (_menuHeight - 8) * scale,
                child: _AllLines(host: host),
              ),
            if (_caption case final words? when !hasWarning)
              PowerCaption(words),
          ],
        );
      },
    ),
  );

  /// On this person's own wire, above whoever talks.
  List<Widget> _waves(BoxConstraints box, double wire, _Group group) {
    Widget wave(String id, double left, double width) => Positioned(
      key: ValueKey('wave $id'),
      left: left,
      top: wireAt(wire, left + width / 2, box.maxWidth) - 20,
      width: width,
      height: 40,
      child: IgnorePointer(
        child: RepaintBoundary(
          child: CustomPaint(painter: WavePainter(widget.time)),
        ),
      ),
    );
    final talkers = [
      for (final (index, caller) in group.shown.indexed)
        if (caller.isTalking) (caller.id, group.heads[index].dx),
    ];
    if (box.maxWidth >= StreetView.besideWidth) {
      return [for (final (id, x) in talkers) wave(id, x - 80, 160)];
    }
    // Too narrow for one above each: the tag would hide the first.
    final left = _tagWidth + 14;
    return [if (talkers.isNotEmpty) wave('of all', left, box.maxWidth - left)];
  }

  /// The menu with all lines, and the room around it.
  double get _menuHeight => widget.isPhone ? 56 : 44;

  /// Where people stand: below the lines, or beside their tags in a low window.
  Rect _area(BoxConstraints box, _Lines lines, bool isBeside) {
    if (isBeside) {
      return Rect.fromLTRB(_tagWidth + 26, 8, box.maxWidth, box.maxHeight);
    }
    // The reflection has the left corner where there is room for it.
    final left = box.maxWidth > 800 && !widget.isPhone ? 190.0 : 0.0;
    return Rect.fromLTRB(left, lines.height, box.maxWidth, box.maxHeight);
  }

  /// This person in the glass, who has no mouth while they are muted. Words elsewhere say
  /// whether others hear them.
  Widget _reflection(BoxConstraints box) {
    final state = host.session.calls.state.value;
    final height = min(box.maxHeight * 0.68, 560.0);
    final size = Size(height * CharacterPainter.box.aspectRatio, height);
    return Positioned(
      left: -height * 0.12,
      bottom: -height * 0.12,
      child: IgnorePointer(
        child: ExcludeSemantics(
          child: Stack(
            children: [
              // So that no lit window shines through the face.
              CustomPaint(size: size, painter: BackingPainter(widget.look)),
              Opacity(
                opacity: state.isDeafened ? 0.28 : 0.5,
                child: StillScene(
                  size: size,
                  pixelRatio: MediaQuery.devicePixelRatioOf(context),
                  ground: Colors.transparent,
                  painter: CharacterPainter(
                    look: CharacterLook.reflection,
                    isTalking: false,
                    hasMouth:
                        host.session.callChannel != null && !state.isMuted,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Gives a place to this person's own line, then to those with someone on them, then to
  /// the others. They stay in the order of the list.
  _Lines _lines(
    BoxConstraints box,
    Map<String, List<SceneCaller>> people,
    double scale, {
    required bool isBeside,
  }) {
    final session = host.session;
    final all = session.voiceChannels;
    final callId = session.callChannel?.id;
    int rank(Channel room) => room.id == callId
        ? 3
        : people[room.id]!.any((caller) => caller.isRecording)
        ? 2
        : people[room.id]!.isNotEmpty
        ? 1
        : 0;
    final byNeed = [...all]
      ..sort((a, b) {
        final need = rank(b) - rank(a);
        return need != 0 ? need : all.indexOf(a) - all.indexOf(b);
      });
    // On a phone, the words about who records take three lines.
    final recorded = widget.isPhone ? 106 : 90;
    double heightOf(Channel room) =>
        (people[room.id]!.any((caller) => caller.isRecording) ? recorded : 50) *
        scale;
    final room = isBeside
        ? box.maxHeight - 16
        : widget.isPhone && callId == null
        // Nobody stands on the street then.
        ? box.maxHeight - 90 * scale
        : box.maxHeight * 0.5;
    const gap = 6.0;
    final menu = _menuHeight * scale;
    final whole = all.fold(0.0, (sum, room) => sum + heightOf(room) + gap);
    final hasMore = whole > room;
    final first = <String>{};
    var used = hasMore ? menu : 0.0;
    for (final one in byNeed) {
      final next = used + heightOf(one) + gap;
      // This person's own is there however small the window is.
      if (hasMore && next > room && (one.id != callId || first.isNotEmpty)) {
        break;
      }
      first.add(one.id);
      used = next;
    }
    final shown = <_Line>[];
    var top = 10.0;
    for (final one in all) {
      if (!first.contains(one.id)) continue;
      shown.add(_Line(one, top, heightOf(one)));
      top += heightOf(one) + gap;
    }
    return _Lines(shown, hasMore, top + (hasMore ? menu : 0));
  }
}

class _Line {
  const _Line(this.room, this.top, this.height);

  final Channel room;
  final double top;
  final double height;

  /// Behind the middle of the tag.
  double get wire => top + height / 2;
}

class _Lines {
  const _Lines(this.shown, this.hasMore, this.height);

  final List<_Line> shown;
  final bool hasMore;

  /// Of all of them, with the menu.
  final double height;
}

/// White words on black over the street. They say nothing about the call.
class PowerCaption extends StatelessWidget {
  const PowerCaption(this.words, {super.key});

  final String words;

  static const length = Duration(milliseconds: 1700);

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: length,
        builder: (_, time, child) => Opacity(
          // In, a while on black, and out.
          opacity: (min(time, 1 - time) * 5.5).clamp(0.0, 1.0),
          child: child,
        ),
        child: ColoredBox(
          color: Colors.black,
          child: Center(
            child: Text(
              words,
              textAlign: TextAlign.center,
              style: PowerLook.eerie.copyWith(
                fontSize: 30,
                color: PowerLook.paper,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// The tag of a voice channel, which is the way to join it, and who else is on it.
class _LineOf extends StatelessWidget {
  const _LineOf({
    required this.host,
    required this.room,
    required this.callers,
    required this.hasNames,
    required this.tagWidth,
  });

  final InterfaceHost host;
  final Channel room;
  final List<SceneCaller> callers;

  /// Whether there is room for who else is on it. The tag has them in its tooltip.
  final bool hasNames;
  final double tagWidth;

  @override
  Widget build(BuildContext context) {
    final door = RoomDoor.of(host, room);
    final recorders = recordersInWords(host, room, callers);
    final isMine = room.id == host.session.callChannel?.id;
    final voices = switch (callers.length) {
      0 => 'Dead air',
      1 => '1 voice',
      final count => '$count voices',
    };
    final tag = TextButton(
      style: TextButton.styleFrom(
        backgroundColor: isMine ? PowerLook.mineTag : PowerLook.plate,
        disabledBackgroundColor: PowerLook.plate,
        foregroundColor: PowerLook.paper,
        disabledForegroundColor: PowerLook.paper,
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        shape: const RoundedRectangleBorder(),
      ),
      onPressed: door.actionOn(host, room),
      child: Semantics(
        label: [door.spoken(room), voices, ?recorders].join('. '),
        excludeSemantics: true,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              room.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: PowerLook.label.copyWith(fontSize: 17),
            ),
            Text(
              switch (door) {
                RoomDoor.joining => 'Connecting…',
                RoomDoor.inside => 'You are on this line',
                RoomDoor.canJoin => '$voices, connect',
                RoomDoor.shut => '$voices, look',
              },
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: PowerLook.label.copyWith(fontSize: 14),
            ),
            if (recorders != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 5,
                  children: [
                    const Icon(recordingIcon, size: 16, color: PowerLook.keyOn),
                    Expanded(
                      child: Text(
                        recorders,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13, height: 1.2),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
    return Row(
      mainAxisSize: hasNames ? MainAxisSize.max : MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: tagWidth < 250 ? 8 : 18,
      children: [
        SizedBox(
          width: tagWidth,
          child: Tooltip(
            message: [
              room.name,
              ?recorders,
              for (final caller in callers) caller.inWords,
            ].join('\n'),
            excludeFromSemantics: true,
            child: tag,
          ),
        ),
        // Those on this person's own line stand on the street.
        if (hasNames && !isMine) Expanded(child: _OnWire(callers)),
      ],
    );
  }
}

/// The names of the people on another line.
class _OnWire extends StatelessWidget {
  const _OnWire(this.callers);

  final List<SceneCaller> callers;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final byNeed = [
        ...callers.where((caller) => caller.mustShow),
        ...callers.where((caller) => !caller.mustShow),
      ];
      if (box.maxWidth < 300) return _narrow(context, box.maxWidth, byNeed);
      final fits = max(1, box.maxWidth ~/ 150);
      final hasMore = callers.length > fits;
      final first = byNeed.take(hasMore ? fits - 1 : fits).toList();
      return Row(
        spacing: 8,
        children: [
          for (final caller in first) Flexible(child: _plate(caller)),
          if (hasMore)
            _Plate(
              children: [_name('and ${callers.length - first.length} more')],
            ),
        ],
      );
    },
  );

  /// On a phone. The tag beside it has their number, so a name of which only the first
  /// letters fit stays away. The sign of a warning does not.
  Widget _narrow(BuildContext context, double width, List<SceneCaller> byNeed) {
    double widthOf(String text) {
      final words = TextPainter(
        text: TextSpan(
          text: text,
          style: ReadingScope.spaced(
            context,
            DefaultTextStyle.of(context).style.merge(_nameStyle),
          ),
        ),
        textDirection: TextDirection.ltr,
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      final width = words.width;
      words.dispose();
      return width;
    }

    // The gap to the next one, the edges of the plate, and the signs beside the name.
    double besideName(SceneCaller caller) =>
        31 +
        (caller.isTalking ? 26 : 0) +
        (caller.mustShow ? 28 : 0) +
        (caller.guest != null ? 62 : 0) +
        switch (caller.closed) {
          Closed.nothing => 0,
          Closed.microphone => 28,
          Closed.everything => 49,
        };

    var left = width;
    final widths = <SceneCaller, double>{};
    for (final caller in byNeed.where((caller) => caller.mustShow)) {
      final needed = besideName(caller);
      if (needed > left) break;
      widths[caller] = needed;
      left -= needed;
    }
    final named = <SceneCaller>{};
    for (final caller in byNeed) {
      final has = widths[caller] ?? 0;
      final beside = besideName(caller);
      final least = beside + widthOf('${caller.name.characters.take(8)}');
      if (least > has + left) break;
      final whole = min(beside + widthOf(caller.name), has + left);
      named.add(caller);
      widths[caller] = whole;
      left -= whole - has;
    }
    return Row(
      children: [
        for (final caller in byNeed)
          if (widths[caller] case final width?)
            Container(
              constraints: BoxConstraints(maxWidth: width),
              padding: const EdgeInsets.only(right: 8),
              child: _plate(caller, hasName: named.contains(caller)),
            ),
      ],
    );
  }

  Widget _plate(SceneCaller caller, {bool hasName = true}) => Tooltip(
    message: caller.inWords,
    excludeFromSemantics: true,
    child: Semantics(
      label: caller.inWords,
      excludeSemantics: true,
      child: _Plate(
        children: [
          if (caller.isTalking && hasName)
            const TalkingSign(
              colour: PowerLook.keyOn,
              ink: PowerLook.plate,
              size: 20,
            ),
          if (hasName) Flexible(child: _name(caller.name)),
          CallerSigns(caller),
        ],
      ),
    ),
  );
}

TextStyle get _nameStyle => PowerLook.label.copyWith(fontSize: 15);

Widget _name(String text) =>
    Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: _nameStyle);

/// Keeps words readable in front of the wires and the sky.
class _Plate extends StatelessWidget {
  const _Plate({required this.children, this.colour = PowerLook.plate});

  final List<Widget> children;
  final Color colour;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: colour,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: children,
      ),
    ),
  );
}

/// A menu with every voice channel. It opens their usual page, which joins nothing by itself
/// and says who records.
class _AllLines extends StatelessWidget {
  const _AllLines({required this.host});

  final InterfaceHost host;

  @override
  Widget build(BuildContext context) {
    final rooms = host.session.voiceChannels;
    return MenuAnchor(
      menuChildren: [
        for (final room in rooms)
          MenuRow(
            icon: Icons.cable,
            text: '${room.name}, ${countInWords(host, room).toLowerCase()}',
            onPressed: () => host.open(room),
          ),
      ],
      builder: (context, menu, _) => TextButton(
        style: TextButton.styleFrom(
          backgroundColor: PowerLook.plate,
          foregroundColor: PowerLook.paper,
          shape: const RoundedRectangleBorder(),
        ),
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        child: Text(
          'All ${rooms.length} lines',
          style: PowerLook.label.copyWith(fontSize: 15),
        ),
      ),
    );
  }
}

class _Nobody extends StatelessWidget {
  const _Nobody({required this.words});

  final String words;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: _Plate(
        children: [
          Flexible(
            child: Text(
              words,
              textAlign: TextAlign.center,
              style: PowerLook.eerie.copyWith(
                fontSize: 20,
                color: PowerLook.paper,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// The people under the wire, and where they stand.
class _Group {
  const _Group._({
    required this.shown,
    required this.more,
    required this.area,
    required this.place,
    required this.scale,
  });

  factory _Group.of(
    Places places,
    List<SceneCaller> all,
    Rect area, {

    /// How wide the place of each is at least.
    required double least,
  }) {
    final fits = max(1, area.width ~/ least);
    final hasMore = all.length > fits;
    // The last place is for the words about the others.
    final shown = places.pick(all, hasMore ? max(1, fits - 1) : fits);
    final tall = area.height / figureBox.height / 1.08;
    final place = min(
      area.width / max(1, shown.length + (hasMore ? 1 : 0)),
      // Wide enough to see the shadow of each, and for the name if warnings leave little room.
      max(least, figureBox.width * tall * 1.55),
    );
    return _Group._(
      shown: shown,
      more: all.length - shown.length,
      area: area,
      place: place,
      // Shoulders may touch, but no face hides another.
      scale: max(0.1, min(tall, place / 150)),
    );
  }

  final List<SceneCaller> shown;
  final int more;
  final Rect area;

  /// How wide the place of each is.
  final double place;
  final double scale;

  /// Whoever is quieter for this person stands further away.
  double _scaleOf(SceneCaller caller) =>
      scale * (0.7 + 0.15 * caller.volume.clamp(0, 2));

  /// Where the place at [index] begins.
  double _left(int index) =>
      area.center.dx +
      place * (index - (shown.length + (more > 0 ? 1 : 0)) / 2);

  /// The tops of their heads.
  List<Offset> get heads => [
    for (final (index, caller) in shown.indexed)
      Offset(
        _left(index) + place / 2,
        area.bottom - (figureBox.height - 14) * _scaleOf(caller),
      ),
  ];

  List<Widget> build(
    BuildContext context,
    InterfaceHost host,
    StreetLook look,
    ValueNotifier<double> time,
  ) => [
    // All bodies first, so that no shadow falls on the name of someone else.
    for (final (index, caller) in shown.indexed)
      Positioned(
        key: ValueKey('body ${caller.id}'),
        left: _left(index) + place / 2 - figureBox.width * _scaleOf(caller) / 2,
        top: area.bottom - figureBox.height * _scaleOf(caller),
        child: IgnorePointer(
          child: ExcludeSemantics(
            child: _Body(
              caller,
              look: look,
              scale: _scaleOf(caller),
              time: time,
            ),
          ),
        ),
      ),
    for (final (index, caller) in shown.indexed)
      Positioned(
        key: ValueKey(caller.id),
        left: _left(index),
        width: place,
        top: max(
          area.top,
          area.bottom - max(80, figureBox.height * _scaleOf(caller)),
        ),
        bottom: 0,
        child: CallerFigure(
          host: host,
          caller: caller,
          child: LayoutBuilder(
            builder: (_, box) => _NamePlate(caller, isLow: box.maxHeight < 80),
          ),
        ),
      ),
    if (more > 0)
      Positioned(
        left: _left(shown.length) + 4,
        width: place - 8,
        bottom: 6,
        child: TextButton(
          style: TextButton.styleFrom(
            backgroundColor: PowerLook.plate,
            foregroundColor: PowerLook.paper,
            padding: const EdgeInsets.all(6),
            shape: const RoundedRectangleBorder(),
          ),
          onPressed: host.openCall,
          child: Text(
            'and $more more',
            textAlign: TextAlign.center,
            style: PowerLook.label.copyWith(fontSize: 15),
          ),
        ),
      ),
  ];
}

class _Body extends StatelessWidget {
  const _Body(
    this.caller, {
    required this.look,
    required this.scale,
    required this.time,
  });

  final SceneCaller caller;
  final StreetLook look;
  final double scale;
  final ValueNotifier<double> time;

  @override
  Widget build(BuildContext context) {
    final character = CharacterLook.of(caller.id);
    return Stack(
      children: [
        StillScene(
          size: CharacterPainter.box * scale,
          pixelRatio: MediaQuery.devicePixelRatioOf(context),
          ground: Colors.transparent,
          painter: CharacterPainter(
            look: character,
            isTalking: caller.isTalking,
            street: look,
          ),
        ),
        if (caller.isTalking)
          RepaintBoundary(
            child: CustomPaint(
              size: figureBox * scale,
              painter: FacePainter(look: character, time: time),
            ),
          ),
      ],
    );
  }
}

/// The name of someone and the usual signs about them, at the bottom of their place.
class _NamePlate extends StatelessWidget {
  const _NamePlate(this.caller, {required this.isLow});

  final SceneCaller caller;

  /// Whether the signs have to stand beside the name.
  final bool isLow;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.bottomCenter,
    child: Padding(
      padding: const EdgeInsets.only(bottom: 6, left: 3, right: 3),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          if (!isLow) CallerSigns(caller),
          _Plate(
            colour: caller.isTalking ? PowerLook.mineTag : PowerLook.plate,
            children: [
              if (caller.isTalking)
                const TalkingSign(
                  colour: PowerLook.paper,
                  ink: PowerLook.mineTag,
                  size: 20,
                ),
              Flexible(
                child: _name(
                  caller.volume == 1
                      ? caller.name
                      : '${caller.name}, ${(caller.volume * 100).round()}%',
                ),
              ),
              if (caller.isSharing)
                const Icon(Icons.monitor, size: 16, color: PowerLook.paper),
              if (isLow) CallerSigns(caller),
            ],
          ),
        ],
      ),
    ),
  );
}
