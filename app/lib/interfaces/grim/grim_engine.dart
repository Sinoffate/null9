import 'dart:async';
import 'dart:math';

import 'package:flutter/semantics.dart' show OrdinalSortKey;
import 'package:material_ui/material_ui.dart';

import '../../theme/reading.dart';
import '../scene_theme.dart';
import '../title_trims.dart';
import '../../call/call_service.dart';
import '../../theme/look.dart';
import '../../events/event_words.dart';
import '../../screens/menu_parts.dart';
import '../../theme/palette.dart';
import '../app_interface.dart';
import '../interface_host.dart';
import '../scene_fonts.dart';
import 'book.dart';
import 'breakable.dart';
import 'choir.dart';
import 'dirt.dart';
import 'drawings.dart';
import 'grim_colours.dart';
import 'grim_state.dart';
import 'hatch.dart';
import 'omens.dart';
import 'parts.dart';
import 'still.dart';
import 'rite.dart';
import 'scenery.dart';
import 'switches.dart';
import 'toys.dart';
import '../../game_servers/game_server_words.dart' show gameServersIcon;

/// A joke: far too much machine for a voice chat. Messages, warnings and the buttons of the
/// call are the ones of the normal view, and nothing here covers or delays them.
final grimEngine = AppInterface(
  id: 'grim_engine',
  name: 'The Grim Engine',
  about: 'A joke. Sixty switches, candles, a choir of skeletons and a duck.',
  picture: (_) =>
      const CustomPaint(size: Size.infinite, painter: _SmallPicture()),
  build: (_, host) => GrimEngine(host: host),
  phone: PhoneInterface(
    build: (_, host) => GrimEngine(host: host, isPhone: true),
    call: (settings) => grimPalette(GrimColours.plainLook, settings),
    page: (settings) => grimPalette(GrimColours.paperLook, settings),
  ),
  pages: GrimColours.pages.of,
  trim: grimTrim,
  fonts: const [SceneFont.grenze, SceneFont.grenzeGotisch],
);

class GrimEngine extends StatefulWidget {
  const GrimEngine({super.key, required this.host, this.isPhone = false});

  final InterfaceHost host;

  /// Then it is one long column. Channels open as pages in its place, and the app shows the
  /// call below it.
  final bool isPhone;

  @override
  State<GrimEngine> createState() => GrimEngineState();
}

@visibleForTesting
class GrimEngineState extends State<GrimEngine> {
  final clock = EngineClock();
  late final GrimState _state = GrimState.of(widget.host.session);
  late final AppLifecycleListener _lifecycle;
  late bool _isInFront = switch (WidgetsBinding.instance.lifecycleState) {
    null || AppLifecycleState.resumed => true,
    _ => false,
  };

  /// It goes on for a while after someone played with it, also without a call.
  static const _patience = Duration(seconds: 20);
  Timer? _rest;

  /// The seconds until the normal view opens, or null.
  int? _countdown;
  Timer? _tick;

  /// The part whose hatch is open.
  GrimModule? _open;

  static const _wearStep = Duration(seconds: 10);
  late final Timer _wear;

  @override
  void initState() {
    super.initState();
    unawaited(Dirt.one.make());
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        _isInFront = state == AppLifecycleState.resumed;
        _move();
      },
    );
    _state.addListener(_stir);
    widget.host.session.addListener(_move);
    _wear = Timer.periodic(_wearStep, (_) => _wearDown());
    _listenForAlarms(widget.host, isOn: true);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _move();
  }

  @override
  void didUpdateWidget(GrimEngine oldWidget) {
    super.didUpdateWidget(oldWidget);
    _listenForAlarms(oldWidget.host, isOn: false);
    _listenForAlarms(widget.host, isOn: true);
    if (oldWidget.host.session == widget.host.session) return;
    oldWidget.host.session.removeListener(_move);
    widget.host.session.addListener(_move);
  }

  @override
  void dispose() {
    _state.removeListener(_stir);
    widget.host.session.removeListener(_move);
    _lifecycle.dispose();
    _rest?.cancel();
    _tick?.cancel();
    _wear.cancel();
    _listenForAlarms(widget.host, isOn: false);
    clock.dispose();
    super.dispose();
  }

  void _stir() {
    _rest?.cancel();
    _rest = Timer(_patience, () {
      _rest = null;
      _move();
    });
    _move();
  }

  bool get _hasCompany {
    final session = widget.host.session;
    final channel = session.callChannel;
    return channel != null && session.callers(channel.id).length > 1;
  }

  /// Everything stands still in the background, for people who want less motion, and while
  /// nobody is there to enjoy it.
  void _move() => clock.isRunning =
      _isInFront &&
      !MediaQuery.disableAnimationsOf(context) &&
      (_hasCompany || _rest != null);

  /// Nothing breaks behind someone's back, or while they are busy with something else.
  void _wearDown() {
    if (!_isInFront || _open != null || _countdown != null) return;
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
    _state.passTime(_wearStep);
  }

  void _openHatch(GrimModule module) {
    _alarms = _alarmsNow();
    setState(() => _open = module);
  }

  void _closeHatch() => setState(() => _open = null);

  /// Everything serious that the app says now.
  Set<Object> _alarms = const {};
  Set<Object> _alarmsNow() {
    final host = widget.host;
    final call = host.session.callState.value;
    return {
      ...host.recordings.names,
      ...call.overdue,
      if (call.notPrivate case final problem?
          when problem != NotPrivate.agreeing)
        problem,
      for (final person in host.session.codeChecks.warnings) person.id,
      if (host.session.callChannel case final channel? when !host.call.maySpeak)
        host.session.muteReason(channel),
    };
  }

  /// The hatch covers no warning, but the game may take all of someone's attention.
  void _listenForAlarms(InterfaceHost host, {required bool isOn}) {
    for (final one in <Listenable>[
      host.recordings,
      host.session,
      host.session.callState,
      host.session.codeChecks,
    ]) {
      isOn ? one.addListener(_onAlarm) : one.removeListener(_onAlarm);
    }
  }

  void _onAlarm() {
    if (_open == null) return;
    final now = _alarmsNow();
    final isNew = now.difference(_alarms).isNotEmpty;
    _alarms = now;
    if (!isNew) return;
    _closeHatch();
    _state.say('The hatch falls shut. Something real needs you.');
  }

  void _unmake(int seconds) {
    if (seconds == 0) {
      _state.unmake();
      widget.host.settings.interface = null;
      return;
    }
    setState(() => _countdown = seconds);
    _tick = Timer(
      const Duration(milliseconds: 900),
      () => _unmake(seconds - 1),
    );
  }

  void _cancel() {
    _tick?.cancel();
    setState(() => _countdown = null);
    _state.closeCovers();
  }

  /// Everything below each other. What is out of sight is not drawn, which saves the battery.
  Widget _small(BuildContext context, BoxConstraints box) {
    final text = ReadingScope.room(context);
    final countdown = _countdown;
    final open = _open;
    final isBehind = countdown != null || open != null;
    // Then the people and the channels come first.
    final isShort = text > 1.3 || MediaQuery.sizeOf(context).height < 480;
    // On a tablet it stands in the middle.
    final beside = max(8.0, (box.maxWidth - 640) / 2);
    final width = box.maxWidth - 2 * beside;
    return Stack(
      fit: StackFit.expand,
      children: [
        const Still(child: CustomPaint(painter: _WallPainter())),
        ExcludeFocus(
          excluding: isBehind,
          child: ExcludeSemantics(
            excluding: isBehind,
            child: ListView(
              padding: const EdgeInsets.symmetric(vertical: 8),
              children: [
                for (final (height, isWide, part) in [
                  if (!isShort) ...[
                    (92.0, false, const NamePlate()),
                    (48.0, true, const CandleShelf()),
                  ],
                  (
                    null,
                    false,
                    Tilted(
                      degrees: -0.7,
                      child: Choir(isPhone: true, isShort: isShort),
                    ),
                  ),
                  (56 * text, true, const Omens(slides: true)),
                  (null, false, Canticles(trailing: _Pages(widget.host))),
                  (
                    RiteOfPassage.phoneHeight + 24 * (text - 1),
                    false,
                    const Tilted(degrees: 0.7, child: RiteOfPassage()),
                  ),
                  (
                    Organ.height,
                    false,
                    const Breakable(GrimModule.organ, child: Organ()),
                  ),
                  (
                    Gauges.height,
                    false,
                    const Breakable(GrimModule.gauges, child: Gauges()),
                  ),
                  (
                    SwitchBoard.heightFor(width),
                    false,
                    const Tilted(degrees: -0.4, child: SwitchBoard()),
                  ),
                  (72.0, false, DangerButton(onUnmake: () => _unmake(5))),
                  (28.0, true, const WisdomTape()),
                ])
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      isWide ? 0 : beside,
                      0,
                      isWide ? 0 : beside,
                      8,
                    ),
                    child: SizedBox(height: height, child: part),
                  ),
              ],
            ),
          ),
        ),
        const IgnorePointer(child: Weather()),
        if (open != null) _hatchPage(open, box),
        if (countdown != null) _Countdown(countdown, onCancel: _cancel),
      ],
    );
  }

  /// The hatch over all of the engine. The warnings and the call panel stay around it.
  Widget _hatchPage(GrimModule open, BoxConstraints box) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _closeHatch();
    },
    child: ColoredBox(
      color: GrimColours.soot,
      // A warning during a call leaves little height on a phone held sideways.
      child: SingleChildScrollView(
        child: Center(
          child: Container(
            // Held sideways, the game gets all of the height, and the buttons of the hatch
            // stand below it.
            height: box.maxHeight < _leastHatch
                ? max(300, box.maxHeight + 52)
                : min(box.maxHeight, 760),
            constraints: const BoxConstraints(maxWidth: 640),
            padding: const EdgeInsets.all(8),
            child: Hatch(
              key: ValueKey(open),
              module: open,
              onClose: _closeHatch,
            ),
          ),
        ),
      ),
    ),
  );

  static const _leastHatch = 420.0;

  /// The looks that the parts of the normal view get here, by what they are made from.
  (bool, bool, String?)? _madeFor;
  late ThemeData _stone, _paper, _plain;

  void _makeThemes(Palette own) {
    final key = (
      own.showsRoleColours,
      own.showsChannelLooks,
      ReadingScope.of(context).appFont,
    );
    if (key == _madeFor) return;
    _madeFor = key;
    ThemeData made(Look look) =>
        SceneTheme.themeIn(context, grimPalette(look, widget.host.settings));
    _stone = made(GrimColours.stoneLook);
    _paper = made(GrimColours.paperLook);
    _plain = made(GrimColours.plainLook);
  }

  @override
  Widget build(BuildContext context) {
    _makeThemes(context.palette);
    final countdown = _countdown;
    final open = _open;
    return GrimScope(
      host: widget.host,
      state: _state,
      clock: clock,
      onRepair: _openHatch,
      child: SceneFonts(
        fonts: GrimFonts.all,
        child: Theme(
          data: _stone,
          child: Material(
            color: GrimColours.soot,
            child: DefaultTextStyle.merge(
              style: GrimFonts.textStyle(16),
              child: LayoutBuilder(
                builder: (context, box) {
                  if (widget.isPhone) return _small(context, box);
                  final plan = _Plan(box.biggest);
                  Widget toy(_Part part, Widget child) {
                    final isCovered =
                        countdown != null ||
                        open != null && _Plan.middle.contains(part);
                    return LayoutId(
                      id: part,
                      child: ExcludeFocus(
                        excluding: isCovered,
                        child: ExcludeSemantics(
                          excluding: isCovered,
                          child: _InOrder(part, child),
                        ),
                      ),
                    );
                  }

                  Widget? toyIfRoom(_Part part, Widget child) =>
                      plan.places.containsKey(part) ? toy(part, child) : null;
                  return FocusTraversalGroup(
                    policy: OrderedTraversalPolicy(),
                    child: CustomMultiChildLayout(
                      delegate: _EngineLayout(plan),
                      // From the back to the front.
                      children: [
                        LayoutId(
                          id: _Part.wall,
                          child: const Still(
                            child: CustomPaint(painter: _WallPainter()),
                          ),
                        ),
                        ?toyIfRoom(_Part.name, const NamePlate()),
                        ?toyIfRoom(_Part.omens, const Omens()),
                        ?toyIfRoom(_Part.shelf, const CandleShelf()),
                        ?toyIfRoom(
                          _Part.choir,
                          const Tilted(degrees: -1.5, child: Choir()),
                        ),
                        ?toyIfRoom(
                          _Part.rite,
                          const Tilted(degrees: 2, child: RiteOfPassage()),
                        ),
                        ?toyIfRoom(
                          _Part.organ,
                          const Breakable(GrimModule.organ, child: Organ()),
                        ),
                        ?toyIfRoom(
                          _Part.gauges,
                          const Breakable(GrimModule.gauges, child: Gauges()),
                        ),
                        toy(
                          _Part.book,
                          Tilted(
                            degrees: 1.2,
                            child: ScriptureBook(
                              paper: _paper,
                              isCovered: open != null,
                            ),
                          ),
                        ),
                        ?toyIfRoom(_Part.sending, const SendingMachine()),
                        toy(
                          _Part.switches,
                          const Tilted(degrees: -1.5, child: SwitchBoard()),
                        ),
                        ?toyIfRoom(
                          _Part.danger,
                          DangerButton(onUnmake: () => _unmake(5)),
                        ),
                        ?toyIfRoom(_Part.tape, const WisdomTape()),
                        LayoutId(
                          id: _Part.air,
                          child: IgnorePointer(
                            child: _Air(plan, hasHatch: open != null),
                          ),
                        ),
                        if (open != null)
                          toy(
                            _Part.hatch,
                            Hatch(
                              key: ValueKey(open),
                              module: open,
                              onClose: _closeHatch,
                            ),
                          ),
                        if (countdown != null)
                          LayoutId(
                            id: _Part.countdown,
                            child: _InOrder(
                              _Part.countdown,
                              _Countdown(countdown, onCancel: _cancel),
                            ),
                          ),
                        // In front of everything, so that nothing can get in its way.
                        LayoutId(
                          id: _Part.plain,
                          child: _InOrder(
                            _Part.plain,
                            Theme(
                              data: _plain,
                              child: PlainPanel(host: widget.host),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The parts in the order that the keyboard and a screen reader go through them.
enum _Part {
  countdown,
  plain,
  hatch,
  book,
  choir,
  rite,
  omens,
  sending,
  gauges,
  switches,
  organ,
  danger,
  shelf,
  name,
  wall,
  tape,
  air,
}

class _InOrder extends StatelessWidget {
  const _InOrder(this.part, this.child);

  final _Part part;
  final Widget child;

  @override
  Widget build(BuildContext context) => FocusTraversalOrder(
    order: NumericFocusOrder(part.index.toDouble()),
    child: FocusTraversalGroup(
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        sortKey: OrdinalSortKey(part.index.toDouble()),
        child: child,
      ),
    ),
  );
}

/// Where everything goes in a window of [size]. Toys that have no room are left out, and the
/// messages get what the others leave.
class _Plan {
  _Plan(this.size) {
    final isWide = size.width >= 1280;
    side = size.width >= 2200
        ? 520
        : isWide
        ? 408
        : 300;
    var top = 0.0, bottom = size.height - _gap;
    if (size.height >= 560) {
      final high = isWide ? 114.0 : 92.0;
      top = 6;
      places[_Part.name] = Rect.fromLTWH(_edge, top, side, high);
      final left = _edge + side + _gap + 2;
      places[_Part.omens] = Rect.fromLTRB(
        left,
        top,
        size.width - _edge,
        top + high,
      );
      top += high + 2;
    }
    if (size.height >= 700) {
      places[_Part.shelf] = Rect.fromLTWH(0, top, size.width, 48);
      top += 48;
    }
    if (size.height >= 620) {
      places[_Part.tape] = Rect.fromLTWH(0, size.height - 28, size.width, 28);
      bottom -= 28;
    }
    top += _gap;
    column = Rect.fromLTRB(
      size.width - _edge - side,
      top,
      size.width - _edge,
      bottom,
    );
    _stack(_edge, side, top, bottom, first: _Part.choir, least: 210, [
      (_Part.rite, RiteOfPassage.height),
      (_Part.organ, Organ.height),
    ]);
    final left = _edge + side + _gap;
    const least = 390.0;
    final isLow =
        bottom - top < least + SendingMachine.height + Gauges.height + 2 * _gap;
    final hasBoth =
        bottom - top >=
        least + SendingMachine.lowHeight + Gauges.lowHeight + 2 * _gap;
    _stack(
      left,
      column.left - _gap - left,
      top,
      bottom,
      first: _Part.book,
      least: least,
      isLow && hasBoth
          ? [
              (_Part.sending, SendingMachine.lowHeight),
              (_Part.gauges, Gauges.lowHeight),
            ]
          : [
              (_Part.sending, SendingMachine.height),
              (_Part.gauges, Gauges.height),
            ],
    );
    // The gauges look best above the messages.
    if ((places[_Part.gauges], places[_Part.book], places[_Part.sending]) case (
      final gauges?,
      final book?,
      final sending?,
    )) {
      final down = gauges.height + _gap;
      places[_Part.gauges] = gauges.shift(Offset(0, book.top - gauges.top));
      places[_Part.book] = book.shift(Offset(0, down));
      places[_Part.sending] = sending.shift(Offset(0, down));
    }
    places[_Part.hatch] = middle
        .map((part) => places[part])
        .nonNulls
        .reduce((all, one) => all.expandToInclude(one));
    if (bottom - top >= 420) places[_Part.danger] = column;
  }

  static const _edge = 8.0, _gap = 6.0;

  /// What an open hatch covers.
  static const middle = {_Part.book, _Part.gauges, _Part.sending};

  final Size size;
  final Map<_Part, Rect> places = {};

  /// How wide the parts on both sides are.
  late final double side;

  /// The right side, which the buttons that just work take their room from.
  late final Rect column;

  /// [first] gets what is left over, and at least [least] of it.
  void _stack(
    double left,
    double width,
    double top,
    double bottom,
    List<(_Part, double)> others, {
    required _Part first,
    required double least,
  }) {
    var room = bottom - top;
    if (room <= 0) return;
    final fitting = [
      for (final (part, height) in others)
        if (room - height - _gap >= least)
          (part, height, room -= height + _gap),
    ];
    places[first] = Rect.fromLTWH(left, top, width, room);
    var y = top + room + _gap;
    for (final (part, height, _) in fitting) {
      places[part] = Rect.fromLTWH(left, y, width, height);
      y += height + _gap;
    }
  }
}

class _EngineLayout extends MultiChildLayoutDelegate {
  _EngineLayout(this.plan);

  final _Plan plan;

  void _put(_Part part, Rect place) {
    if (!hasChild(part)) return;
    layoutChild(
      part,
      BoxConstraints.tight(Size(max(0, place.width), max(0, place.height))),
    );
    positionChild(part, place.topLeft);
  }

  @override
  void performLayout(Size size) {
    const gap = _Plan._gap;
    final column = plan.column;
    final hasDanger = hasChild(_Part.danger);
    final isBeside = hasDanger && column.width >= 400;
    final plainWidth = isBeside ? column.width - 126 - gap : column.width;
    // It may take the whole side, and more only by scrolling.
    final plain = layoutChild(
      _Part.plain,
      BoxConstraints(
        minWidth: plainWidth,
        maxWidth: plainWidth,
        maxHeight: max(0, size.height - gap),
      ),
    );
    final plainTop = min(column.bottom, size.height) - plain.height;
    positionChild(
      _Part.plain,
      Offset(column.right - plainWidth, max(0, plainTop)),
    );
    var end = max(column.top, plainTop - gap);
    if (hasDanger) {
      if (isBeside) {
        final high = min(plain.height, 200.0);
        _put(
          _Part.danger,
          Rect.fromLTWH(column.left, column.bottom - high, 126, high),
        );
      } else {
        final high = min(66.0, end - column.top);
        _put(
          _Part.danger,
          Rect.fromLTWH(column.left, end - high, column.width, high),
        );
        end = max(column.top, end - high - gap);
      }
    }
    _put(
      _Part.switches,
      Rect.fromLTRB(column.left, column.top, column.right, end),
    );
    for (final MapEntry(key: part, value: place) in plan.places.entries) {
      if (part != _Part.danger) _put(part, place);
    }
    for (final part in [_Part.wall, _Part.air, _Part.countdown]) {
      _put(part, Offset.zero & size);
    }
  }

  @override
  bool shouldRelayout(_EngineLayout old) => old.plan.size != plan.size;
}

/// What hangs in front of the machine and takes no clicks.
class _Air extends StatelessWidget {
  const _Air(this.plan, {required this.hasHatch});

  final _Plan plan;

  /// Whether the hatch is open, which would cut off what hangs over its edges.
  final bool hasHatch;

  @override
  Widget build(BuildContext context) {
    final book = plan.places[_Part.book]!;
    final hasShelf = plan.places.containsKey(_Part.shelf);
    Widget oath(String text, Offset at, double degrees) => Positioned(
      left: at.dx,
      top: at.dy,
      width: Oath.size.width,
      height: Oath.size.height,
      child: Oath(text, degrees: degrees),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        Still(child: CustomPaint(painter: _CablesPainter(plan))),
        // Only over the edges of the plates, never over words.
        if (hasShelf && plan.places.containsKey(_Part.organ)) ...[
          if (plan.places[_Part.rite] case final rite? when !hasHatch) ...[
            oath(
              'I vow to mute whilst eating',
              rite.topRight.translate(-26, -24),
              4,
            ),
            oath(
              'The sand\u00ADwich endures',
              rite.bottomRight.translate(-13, -158),
              -6,
            ),
          ],
          if (plan.side >= 400) ...[
            if (!hasHatch)
              oath(
                'No update on a raid night',
                plan.column.bottomLeft.translate(-28, -150),
                -5,
              ),
            Positioned(
              right: 14,
              top: plan.column.top - 1,
              width: 140,
              child: const NightNote(),
            ),
          ],
          if (!hasHatch)
            Positioned(
              left: book.right - 26,
              top: plan.places[_Part.shelf]!.top,
              width: 58,
              height: 100,
              child: const RepaintBoundary(child: SwingingLantern()),
            ),
        ],
        const Weather(),
      ],
    );
  }
}

/// Cables along the edges of the plates, and what drips from the shelf.
class _CablesPainter extends CustomPainter {
  const _CablesPainter(this.plan);

  final _Plan plan;

  static void _cable(Canvas canvas, Offset from, Offset to, Color light) {
    final way = to - from;
    final aside = Offset(-way.dy, way.dx) / way.distance * 7;
    final path = Path()..moveTo(from.dx, from.dy);
    for (var part = 1; part <= 4; part++) {
      final end = from + way * (part / 4);
      final middle =
          from + way * ((part - 0.5) / 4) + (part.isOdd ? aside : -aside);
      path.quadraticBezierTo(middle.dx, middle.dy, end.dx, end.dy);
    }
    for (final (colour, width) in [
      (const Color(0xFF030202), 8.0),
      (light, 3.0),
    ]) {
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..color = colour
          ..strokeWidth = width,
      );
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    const copper = Color(0xFF6A3520), rope = Color(0xFF6E5C39);
    final book = plan.places[_Part.book]!;
    final top = plan.column.top - 4, bottom = plan.column.bottom + 2;
    final left = book.left - 3, right = book.right + 3;
    _cable(canvas, Offset(left, top), Offset(left, bottom), copper);
    _cable(canvas, Offset(right, top), Offset(right, bottom), rope);
    if (plan.places[_Part.rite] case final rite?) {
      final y = rite.top - 3;
      _cable(canvas, Offset(rite.left + 90, y), Offset(left, y), rope);
    }
    if (plan.places[_Part.sending] case final sending?) {
      final y = sending.top - 3;
      _cable(canvas, Offset(left, y), Offset(right, y), copper);
    }
    if (plan.places[_Part.shelf] case final shelf?) {
      for (var n = 0; 4 + n * 31.5 < size.width; n++) {
        final drip = Rect.fromLTWH(
          4 + n * 31.5 + n * 7 % 13,
          shelf.bottom - 2,
          3 + n % 3 * 2,
          5 + n * 11 % 13,
        );
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            drip,
            bottomLeft: const Radius.circular(4),
            bottomRight: const Radius.circular(4),
          ),
          Paint()
            ..shader = const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF0A0605), Color(0xFF4A1C0E)],
            ).createShader(drip),
        );
      }
    }
  }

  @override
  bool shouldRepaint(_CablesPainter old) => old.plan.size != plan.size;
}

/// The buttons of the call, as the normal view has them. They never move, tilt or get dirty.
class PlainPanel extends StatelessWidget {
  const PlainPanel({super.key, required this.host});

  final InterfaceHost host;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Material(
      color: palette.bar,
      textStyle: TextStyle(
        fontFamily: palette.buttonFont,
        fontSize: 14,
        color: palette.listText,
      ),
      child: ListenableBuilder(
        listenable: host.session,
        builder: (context, _) => SingleChildScrollView(
          // Mute and leave stand at the bottom, so that end shows first.
          reverse: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 6, 8, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: const Text(
                          'Buttons that just work',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                    _Pages(host),
                  ],
                ),
              ),
              if (host.session.callChannel == null)
                const Padding(
                  padding: EdgeInsets.fromLTRB(14, 6, 14, 14),
                  child: Text('You are in no call. Nobody hears you.'),
                ),
              host.callBar(),
            ],
          ),
        ),
      ),
    );
  }
}

/// The way to what this interface does not draw itself.
class _Pages extends StatelessWidget {
  const _Pages(this.host);

  final InterfaceHost host;

  @override
  Widget build(BuildContext context) => MenuAnchor(
    menuChildren: [
      for (final (page, icon, text) in [
        (InterfacePage.search, Icons.search, 'Search'),
        (InterfacePage.threads, Icons.forum_outlined, 'Threads'),
        if (host.session.server case final server?
            when host.session.streams.of(server.id) != null)
          (InterfacePage.streams, Icons.podcasts, 'Streams'),
        if (host.session.hasEventsPage)
          (InterfacePage.events, eventsIcon, 'Events'),
        if (host.session.hasGameServers)
          (InterfacePage.gameServers, gameServersIcon, 'Game servers'),
        if (host.session.seerrAddress != null)
          (InterfacePage.requests, Icons.movie_outlined, 'Requests on Plex'),
        (InterfacePage.people, Icons.people_outline, 'People'),
      ])
        MenuRow(icon: icon, text: text, onPressed: () => host.openPage(page)),
    ],
    builder: (context, menu, _) => TextButton(
      onPressed: () => menu.isOpen ? menu.close() : menu.open(),
      child: const Text('Pages'),
    ),
  );
}

class _Countdown extends StatelessWidget {
  const _Countdown(this.seconds, {required this.onCancel});

  final int seconds;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: const Color(0xF03C0404),
    child: Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          children: [
            const DrawnPicture(skull, width: 150, colour: Color(0xFFE2D4AE)),
            Semantics(
              liveRegion: true,
              label: 'Normal view in $seconds',
              excludeSemantics: true,
              child: Text(
                '$seconds',
                style: GrimFonts.titleStyle(
                  220,
                  weight: 900,
                  height: 0.95,
                  color: GrimColours.bone,
                ),
              ),
            ),
            Text(
              'The engine is unmade. Take your sandwich and your skulls.',
              style: GrimFonts.titleStyle(34, color: GrimColours.bone),
            ),
            const SizedBox(height: 22),
            FilledButton(
              autofocus: true,
              style: FilledButton.styleFrom(
                backgroundColor: GrimColours.bone,
                foregroundColor: const Color(0xFF3A0D0C),
                minimumSize: const Size(200, 58),
                textStyle: GrimFonts.titleStyle(26),
              ),
              onPressed: onCancel,
              child: const Text('Cancel, I like the darkness'),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Dark boards behind the machine.
class _WallPainter extends CustomPainter {
  const _WallPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFF1B1516),
    );
    final gap = Paint()..color = const Color(0xFF0D0A0B);
    final edge = Paint()..color = const Color(0xFF241B1B);
    for (var x = 34.0; x < size.width; x += 40) {
      canvas
        ..drawRect(Rect.fromLTWH(x, 0, 4, size.height), gap)
        ..drawRect(Rect.fromLTWH(x + 4, 0, 2, size.height), edge);
    }
  }

  @override
  bool shouldRepaint(_WallPainter old) => false;
}

/// For the settings: a skull between cogs, candles and switches.
class _SmallPicture extends CustomPainter {
  const _SmallPicture();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    const _WallPainter().paint(canvas, size);
    paintCog(canvas, const Offset(20, 24), 34, const Color(0xFF6A2A20), 0.2);
    paintCog(
      canvas,
      Offset(size.width - 18, size.height - 34),
      40,
      GrimColours.brass,
      0.5,
    );
    skull.paintIn(
      canvas,
      Rect.fromCenter(
        center: Offset(size.width / 2, size.height * 0.42),
        width: 58,
        height: 64,
      ),
      const Color(0xFFD8C9A3),
    );
    canvas.save();
    canvas.translate(size.width / 2 - 78, size.height - 30);
    for (final (n, kind) in SwitchKind.values.indexed) {
      SwitchPainter(
        kind,
        n.isEven ? 1 : 0,
        isOn: n.isEven,
      ).paint(canvas, const Size(30, 26));
      canvas.translate(32, 0);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SmallPicture old) => false;
}
