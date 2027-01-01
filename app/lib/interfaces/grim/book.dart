import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../api/models.dart';
import '../../profiles/person_picture.dart';
import '../../screens/timeline_view.dart';
import '../../state/timeline.dart';
import '../../theme/palette.dart';
import '../../theme/reading.dart';
import '../scene_fonts.dart';
import '../text_channels.dart';
import 'breakable.dart';
import 'drawings.dart';
import 'grim_colours.dart';
import 'grim_state.dart';
import 'parts.dart';
import 'still.dart';

/// The open text channel on old paper, below a row of tabs. The messages and the field to
/// write in are the ones of the normal view.
class ScriptureBook extends StatelessWidget {
  const ScriptureBook({
    super.key,
    required this.paper,
    required this.isCovered,
  });

  final ThemeData paper;

  /// Whether nobody can see the messages. They then have to be gone, because the app marks as
  /// read what it shows. What someone was writing stays with the channel.
  final bool isCovered;

  /// Upside down for bats, and in the old hand for heretics. A screen reader notices neither.
  static Widget _bent(Widget messages) => ToyBuilder(
    builder: (context, state) => Sprung(
      value: state.isOn('Bat text') ? pi : 0,
      duration: const Duration(milliseconds: 700),
      curve: Curves.easeInOut,
      builder: (context, turn) => Transform.rotate(
        angle: turn,
        child: PictureShade(
          colour: const Color(0x59402A16),
          child: DefaultTextStyle.merge(
            style: state.isOn('Heresy')
                ? TextStyle(
                    fontFamily: SceneFont.grenzeGotisch.family,
                    fontFamilyFallback: const [Palette.textFont],
                  )
                : null,
            child: messages,
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final host = GrimScope.of(context).host;
    if (isCovered) {
      return const GrimPanel(colour: GrimColours.wood, child: SizedBox());
    }
    final channel = host.textChannel;
    return GrimPanel(
      colour: GrimColours.wood,
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Tabs(),
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                border: Border.all(color: const Color(0xFF6D1210), width: 3),
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Still(
                    child: CustomPaint(
                      painter: PlatePainter(
                        GrimColours.parchment,
                        hasEdge: false,
                        dirt: 0.22,
                      ),
                    ),
                  ),
                  Theme(
                    data: paper,
                    child: Material(
                      type: MaterialType.transparency,
                      child: channel == null
                          ? const Center(
                              child: Text(
                                'There is no text channel here that you can see.',
                              ),
                            )
                          : MessagesFrame(
                              wrap: _bent,
                              child: host.channelPart(channel),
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

/// The text channels. Those that don't fit are in a menu behind the last tab.
class _Tabs extends StatelessWidget {
  const _Tabs();

  static const _height = 44.0, _width = 112.0, _gap = 4.0;
  static const _codes = [
    'Canticle I',
    'Canticle II',
    'Psalm IX',
    'Lost verse',
    'War hymn',
    'Icons',
    'Dirge III',
    'Torn page',
  ];

  static String _news(Channel one) => one.unread == 0
      ? one.name
      : one.mentions > 0
      ? '${one.name}, ${one.unread} new, for you'
      : '${one.name}, ${one.unread} new';

  Widget _tab({
    required String code,
    required String name,
    required bool isOpen,
    required bool isNew,
    required VoidCallback onTap,
  }) => GrimTap(
    label: name,
    isOn: isOpen,
    tooltip: name,
    onTap: onTap,
    child: Still(
      child: CustomPaint(
        painter: _TabPainter(isOpen: isOpen, isNew: isNew),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(7, 5, 7, 0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (final (text, style) in [
                (code, GrimFonts.titleStyle(14)),
                (name, GrimFonts.textStyle(16, height: 1.05)),
              ])
                Flexible(
                  child: Text(
                    text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: style.copyWith(
                      color: isOpen || isNew
                          ? GrimColours.ink
                          : const Color(0xFFF3E6C4),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final GrimScope(:host, :state) = GrimScope.of(context);
    final session = host.session;
    return SizedBox(
      height: ReadingScope.room(context, _height).clamp(44, 60),
      child: ListenableBuilder(
        listenable: session,
        builder: (context, _) => LayoutBuilder(
          builder: (context, box) {
            final all = textChannels(session);
            final open = host.textChannel?.id;
            final room = max(1, (box.maxWidth + _gap) ~/ (_width + _gap));
            final shown = firstChannels(
              all,
              all.length <= room ? room : max(1, room - 1),
              open,
            );
            void show(Channel one) {
              host.open(one);
              state.say('The book falls open at ${one.name}.');
            }

            final hidden = all.length - shown.length;
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: _gap,
              children: [
                for (final one in shown)
                  Expanded(
                    child: _tab(
                      code: _codes[all.indexOf(one) % _codes.length],
                      name: _news(one),
                      isOpen: one.id == open,
                      isNew: one.unread > 0,
                      onTap: () => show(one),
                    ),
                  ),
                if (hidden > 0)
                  Expanded(
                    child: MenuAnchor(
                      menuChildren: [
                        for (final one in all)
                          MenuItemButton(
                            onPressed: () => show(one),
                            child: Text(_news(one)),
                          ),
                      ],
                      builder: (context, menu, _) => _tab(
                        code: 'Apocrypha',
                        name: 'and $hidden more',
                        isOpen: false,
                        isNew: false,
                        onTap: () => menu.isOpen ? menu.close() : menu.open(),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// The text channels on a phone, where each opens as a page. The rest are in a menu behind
/// the last tab.
class Canticles extends StatelessWidget {
  const Canticles({super.key, required this.trailing});

  /// Beside the title.
  final Widget trailing;

  static const _most = 8;

  @override
  Widget build(BuildContext context) {
    final GrimScope(:host) = GrimScope.of(context);
    const tabs = _Tabs();
    return GrimPanel(
      colour: GrimColours.wood,
      label: 'Text channels',
      child: ListenableBuilder(
        listenable: host.session,
        builder: (context, _) {
          final all = textChannels(host.session);
          final shown = firstChannels(
            all,
            all.length <= _most ? _most : _most - 1,
            null,
          );
          final hidden = all.length - shown.length;
          final cells = [
            for (final one in shown)
              tabs._tab(
                code: _Tabs._codes[all.indexOf(one) % _Tabs._codes.length],
                name: _Tabs._news(one),
                isOpen: false,
                isNew: one.unread > 0,
                onTap: () => host.open(one),
              ),
            if (hidden > 0)
              MenuAnchor(
                menuChildren: [
                  for (final one in all)
                    MenuItemButton(
                      onPressed: () => host.open(one),
                      child: Text(_Tabs._news(one)),
                    ),
                ],
                builder: (context, menu, _) => tabs._tab(
                  code: 'Apocrypha',
                  name: 'and $hidden more',
                  isOpen: false,
                  isNew: false,
                  onTap: () => menu.isOpen ? menu.close() : menu.open(),
                ),
              ),
          ];
          final text = ReadingScope.room(context);
          final across = text > 1.4 ? 1 : 2;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 6,
            children: [
              Row(
                children: [
                  const SizedBox(width: 12),
                  const Expanded(child: PlateTitle('Book of canticles')),
                  trailing,
                ],
              ),
              if (all.isEmpty)
                const Text('There is no text channel here that you can see.'),
              for (var n = 0; n < cells.length; n += across)
                SizedBox(
                  height: max(48, 46 * text),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 6,
                    children: [
                      for (var m = n; m < n + across; m++)
                        Expanded(
                          child: m < cells.length
                              ? cells[m]
                              : const SizedBox.shrink(),
                        ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _TabPainter extends CustomPainter {
  const _TabPainter({required this.isOpen, required this.isNew});

  final bool isOpen;
  final bool isNew;

  @override
  void paint(Canvas canvas, Size size) {
    final shape = RRect.fromRectAndCorners(
      Offset.zero & size,
      topLeft: const Radius.elliptical(18, 12),
      topRight: const Radius.elliptical(18, 12),
    );
    canvas
      ..drawRRect(shape, Paint()..color = GrimColours.black)
      ..drawRRect(
        shape.deflate(2),
        Paint()
          ..color = isOpen
              ? GrimColours.parchment
              : isNew
              ? const Color(0xFFB9862F)
              : const Color(0xFF2C0F0C),
      );
  }

  @override
  bool shouldRepaint(_TabPainter old) =>
      old.isOpen != isOpen || old.isNew != isNew;
}

/// What a message seems to go through. In truth it left at once, and unchanged: the show only
/// begins when the app has it on its way, and has no part in that.
class SendingMachine extends StatefulWidget {
  const SendingMachine({super.key});

  static const height = 158.0;

  /// With one line less, where the gauges would not fit otherwise.
  static const lowHeight = 122.0;

  static const steps = [
    'Weighing the soul of your words.',
    'The quill admires the commas.',
    'The duck hears your confession. The duck forgives.',
    'Stamped by an office that burned down.',
    'Loading the cannon with your feelings.',
  ];
  static const stepTime = Duration(milliseconds: 750);

  @override
  State<SendingMachine> createState() => _SendingMachineState();
}

class _SendingMachineState extends State<SendingMachine> {
  Timeline? _timeline;

  /// The newest message that is known here already.
  String? _seen;
  Timer? _timer;

  /// Null between two shows.
  int? _step;
  late GrimState _state;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final GrimScope(:host, :state) = GrimScope.of(context);
    _state = state;
    final channel = host.textChannel;
    final timeline = channel == null ? null : host.session.timelineOf(channel);
    if (timeline == _timeline) return;
    _timeline?.removeListener(_look);
    _stop();
    _timeline = timeline?..addListener(_look);
    _seen = timeline?.pending.lastOrNull?.nonce;
  }

  @override
  void dispose() {
    _timeline?.removeListener(_look);
    _timer?.cancel();
    super.dispose();
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
    _step = null;
  }

  void _look() {
    final pending = _timeline!.pending;
    final newest = pending.lastOrNull;
    if (_step != null &&
        pending.any((one) => one.problem != null || one.isWaiting)) {
      // The message itself says what is wrong.
      return setState(_stop);
    }
    if (newest == null || newest.nonce == _seen) return;
    _seen = newest.nonce;
    if (_state.broken.contains(GrimModule.sending)) {
      final channel = GrimScope.of(context).host.textChannel!;
      return _state.say(
        'The cannon is jammed. The duck carries it to ${channel.name} by hand.',
      );
    }
    if (_step != null || MediaQuery.disableAnimationsOf(context)) return;
    _show(0);
  }

  void _show(int step) {
    if (step == SendingMachine.steps.length) {
      setState(_stop);
      return _state.say('Your words left long ago. This was only for show.');
    }
    setState(() => _step = step);
    _timer = Timer(SendingMachine.stepTime, () => _show(step + 1));
  }

  static const _stops = [34.0, 146.0, 266.0, 384.0, 520.0];

  @override
  Widget build(BuildContext context) {
    final step = _step;
    return Breakable(
      GrimModule.sending,
      child: GrimPanel(
        colour: const Color(0xFF150E18),
        label: 'Sending machine and book of grudges',
        padding: const EdgeInsets.fromLTRB(14, 9, 14, 8),
        child: Still(
          child: LayoutBuilder(
            builder: (context, box) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 3,
              children: [
                SizedBox(
                  height: box.maxHeight < 120 ? 42 : 60,
                  child: Sprung(
                    value: _stops[step ?? 0],
                    duration: const Duration(milliseconds: 500),
                    curve: Curves.easeInOut,
                    builder: (context, at) => CustomPaint(
                      painter: _MachinePainter(step == null ? null : at),
                    ),
                  ),
                ),
                ExcludeSemantics(
                  child: Text(
                    step == null
                        ? 'Scales, quill, hooded duck, stamp, cannon. All ready, and '
                              'tired.'
                        : SendingMachine.steps[step],
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GrimFonts.textStyle(
                      16,
                      color: const Color(0xFFF3CF78),
                    ),
                  ),
                ),
                Expanded(child: _Grudges(lines: box.maxHeight < 120 ? 2 : 3)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MachinePainter extends CustomPainter {
  const _MachinePainter(this.at);

  /// Where the skull is, or null without one.
  final double? at;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = min(size.width / 564, size.height / 66);
    canvas
      ..translate((size.width - 564 * scale) / 2, 0)
      ..scale(scale);
    sendingMachine.paint(canvas, GrimColours.bone);
    if (at case final at?) {
      skull.paintIn(canvas, Rect.fromLTWH(at, 26, 30, 33), Colors.white);
    }
  }

  @override
  bool shouldRepaint(_MachinePainter old) => old.at != at;
}

/// The last things that the engine had to say.
class _Grudges extends StatelessWidget {
  const _Grudges({required this.lines});

  final int lines;

  @override
  Widget build(BuildContext context) => ToyBuilder(
    builder: (context, state) => Row(
      spacing: 14,
      children: [
        Text(
          'Book of\ngrudges',
          textScaler: TextScaler.noScaling,
          style: GrimFonts.titleStyle(19),
        ),
        Expanded(
          child: ClipRect(
            child: OverflowBox(
              maxHeight: double.infinity,
              alignment: Alignment.topLeft,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (n, line) in state.lines.take(lines).indexed)
                    Semantics(
                      liveRegion: n == 0,
                      child: Text(
                        line,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GrimFonts.textStyle(
                          16,
                          color: const [
                            Color(0xFFFFCF5C),
                            GrimColours.dust,
                            Color(0xFFA3967A),
                          ][n],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
