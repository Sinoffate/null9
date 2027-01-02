import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../theme/half_of_day.dart';
import '../../theme/reading.dart';
import '../title_trims.dart';
import '../../api/models.dart';
import '../../screens/call_bar.dart';
import '../../screens/closed_sign.dart';
import '../app_interface.dart';
import '../call_dock.dart';
import '../interface_host.dart';
import '../scene_channel.dart';
import '../scene_fonts.dart';
import '../scene_motion.dart';
import '../scene_pages.dart';
import '../scene_people.dart';
import '../scene_theme.dart';
import '../text_channels.dart';
import 'power_drawing.dart';
import 'power_look.dart';
import 'power_words.dart';
import 'street_view.dart';

final powerInterface = AppInterface(
  id: 'power_lines',
  name: 'Power lines',
  about: 'Voice channels are wires over a street, seen from a room of screens.',
  picture: (_) => const PowerPicture(),
  build: (_, host) => _withFonts(PowerInterface(host: host)),
  phone: PhoneInterface(
    build: (_, host) => _withFonts(PowerInterface(host: host, isPhone: true)),
    call: (_) => PowerLook.desk,
    page: (_) => PowerLook.desk,
  ),
  pages: PowerLook.pages.of,
  dayAndNight: 'a day and a night outside the window',
  trim: powerTrim,
  fonts: const [SceneFont.dotGothic16],
);

Widget _withFonts(Widget child) => SceneFonts(
  fonts: const [SceneFont.dotGothic16, SceneFont.zenOldMincho],
  child: child,
);

/// The app as a dark room with old screens. Outside the window, voice channels are wires,
/// and the people in the call stand under theirs.
class PowerInterface extends StatefulWidget {
  const PowerInterface({super.key, required this.host, this.isPhone = false});

  final InterfaceHost host;

  /// Then the call and the messages are not on it, because the app shows those itself.
  final bool isPhone;

  @override
  State<PowerInterface> createState() => _PowerInterfaceState();
}

class _PowerInterfaceState extends State<PowerInterface> {
  static const _isDay = 'power_lines.is_day';

  final _places = Places();

  InterfaceHost get host => widget.host;

  StreetLook get _look => switch (host.settings.followedHalf) {
    HalfOfDay.day => StreetLook.day,
    HalfOfDay.night => StreetLook.night,
    null =>
      host.settings.choice<bool>(_isDay) ?? false
          ? StreetLook.day
          : StreetLook.night,
  };

  /// Not while it is day and night by itself.
  bool get _hasSwitch => host.settings.followedHalf == null;

  void _flip() {
    final isDay = _look == StreetLook.day;
    setState(() => host.settings.setChoice(_isDay, isDay ? null : true));
  }

  @override
  Widget build(BuildContext context) => SceneTheme(
    palette: PowerLook.desk,
    style: PowerLook.label.copyWith(fontSize: 16),
    child: ColoredBox(
      color: PowerLook.room,
      child: ListenableBuilder(
        listenable: Listenable.merge([
          host.session.talking,
          host.session.calls.state,
          host.recordings,
        ]),
        builder: (context, _) => SceneMotion(
          isLively: _isLively,
          // Eight pictures a second, as in drawn films. It is also less than half the work.
          step: const Duration(milliseconds: 125),
          builder: widget.isPhone ? _small : _room,
        ),
      ),
    ),
  );

  /// A quiet room costs nothing.
  bool get _isLively {
    final call = host.session.callChannel;
    return call != null &&
        host.session
            .callers(call.id)
            .keys
            .any((id) => host.session.isTalkingIn(call.id, id));
  }

  Widget _room(BuildContext context, ValueNotifier<double> time) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Expanded(
        child: LayoutBuilder(
          builder: (context, box) => _desk(context, box, time),
        ),
      ),
      CallDock(host: host, buttonBuilder: (control) => _Key(control)),
    ],
  );

  /// For a phone: the street with the monitors below it. It scrolls where warnings about the
  /// call or large text leave little height.
  Widget _small(BuildContext context, ValueNotifier<double> time) =>
      LayoutBuilder(
        builder: (context, box) {
          final text = max(1.0, ReadingScope.room(context));
          final full = 70 + 60 * text;
          // Then the monitors are only names at the top, and the street gets the height.
          final isLow = box.maxHeight < 330 * text + full;
          final row = isLow ? max(56.0, 34 + 22 * text) : full;
          final call = host.session.callChannel;
          final isRecorded =
              call != null &&
              sceneCallers(host, call).any((caller) => caller.isRecording);
          // Enough for people beside the lines, or below this person's own line and the menu.
          final least = box.maxWidth >= StreetView.besideWidth
              ? 200 * text
              : 108 + (isRecorded ? 186 : 130) * text;
          final desk = SizedBox(
            height: row,
            child: Row(
              children: [
                Expanded(child: _slidingMonitors(text, isLow: isLow)),
                Flex(
                  direction: isLow ? Axis.horizontal : Axis.vertical,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    ScenePages(
                      host: host,
                      colour: PowerLook.paper,
                      style: PowerLook.label.copyWith(fontSize: 16),
                    ),
                    if (_hasSwitch)
                      LightSwitch(
                        look: _look,
                        onTap: _flip,
                        isSmall: true,
                        hasWord: !isLow,
                      ),
                  ],
                ),
                const SizedBox(width: 6),
              ],
            ),
          );
          return SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (isLow) desk,
                SizedBox(
                  height: max(least, box.maxHeight - row),
                  child: StreetView(
                    host: host,
                    look: _look,
                    places: _places,
                    time: time,
                    isPhone: true,
                  ),
                ),
                if (!isLow) desk,
              ],
            ),
          );
        },
      );

  /// All of them, those with something new first.
  Widget _slidingMonitors(double text, {required bool isLow}) {
    final all = textChannels(host.session);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: EdgeInsets.fromLTRB(14, isLow ? 1 : 8, 0, isLow ? 1 : 8),
      child: Row(
        children: [
          for (final channel in [
            ...all.where((one) => one.unread > 0),
            ...all.where((one) => one.unread == 0),
          ])
            SizedBox(
              key: ValueKey('monitor ${channel.id}'),
              width: 124 * text,
              child: _Monitor(
                channel,
                isOpen: false,
                isLow: isLow,
                onTap: () => host.open(channel),
              ),
            ),
        ],
      ),
    );
  }

  Widget _desk(
    BuildContext context,
    BoxConstraints box,
    ValueNotifier<double> time,
  ) {
    // A small window needs the height for the street.
    final isLow = box.maxHeight < 600;
    // Many warnings about the call can take most of it.
    final isTiny = box.maxHeight < 330 * max(1, ReadingScope.room(context));
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: DecoratedBox(
                  position: DecorationPosition.foreground,
                  decoration: const BoxDecoration(
                    border: Border(
                      right: BorderSide(color: PowerLook.frame, width: 14),
                      bottom: BorderSide(color: PowerLook.frame, width: 12),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.only(right: 14, bottom: 12),
                    child: StreetView(
                      host: host,
                      look: _look,
                      places: _places,
                      time: time,
                    ),
                  ),
                ),
              ),
              _monitors(context, isLow: isLow, isTiny: isTiny),
            ],
          ),
        ),
        SizedBox(
          width: (box.maxWidth * 0.32).clamp(320.0, 640.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: _screen()),
              if (!isLow)
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 16, 10),
                  child: Row(
                    spacing: 16,
                    children: [
                      _Machine(time),
                      if (_hasSwitch) LightSwitch(look: _look, onTap: _flip),
                      Expanded(
                        child: ExcludeSemantics(
                          child: Text(
                            PowerWords.whisperOf(host.textChannel?.id ?? ''),
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: PowerLook.eerie.copyWith(fontSize: 18),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _screen() {
    final channel = host.textChannel;
    return Container(
      margin: const EdgeInsets.fromLTRB(8, 10, 16, 10),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 26),
      decoration: monitorCase(radius: 22),
      child: Material(
        color: PowerLook.desk.main,
        borderRadius: BorderRadius.circular(6),
        clipBehavior: Clip.antiAlias,
        child: channel == null
            ? const Center(child: Text('There is no text channel here.'))
            : Stack(
                fit: StackFit.expand,
                children: [
                  SceneChannel(host: host, channel: channel),
                  if (!MediaQuery.highContrastOf(context))
                    const IgnorePointer(
                      child: RepaintBoundary(
                        child: CustomPaint(painter: ScanlinePainter()),
                      ),
                    ),
                ],
              ),
      ),
    );
  }

  /// The name of the server, and a small monitor for each text channel.
  Widget _monitors(
    BuildContext context, {
    required bool isLow,
    required bool isTiny,
  }) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 14, 10),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      spacing: 12,
      children: [
        SizedBox(
          width: 130,
          child: Column(
            mainAxisSize: MainAxisSize.min,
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
                    style: PowerLook.label.copyWith(fontSize: 20),
                  ),
                ),
              ScenePages(
                host: host,
                colour: PowerLook.paper,
                style: PowerLook.label.copyWith(fontSize: 16),
              ),
              if (isLow && !isTiny && _hasSwitch)
                LightSwitch(look: _look, onTap: _flip, isSmall: true),
            ],
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              final all = textChannels(host.session);
              // Wide enough for most names, and narrower before one is left out.
              final fits = max(1, box.maxWidth ~/ 116);
              final hasMore = all.length > fits;
              final width = min(
                160.0,
                box.maxWidth / (hasMore ? fits : max(1, all.length)),
              );
              return Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final channel in firstChannels(
                    all,
                    hasMore ? max(1, fits - 1) : fits,
                    host.textChannel?.id,
                  ))
                    SizedBox(
                      key: ValueKey('monitor ${channel.id}'),
                      width: width,
                      child: _Monitor(
                        channel,
                        isOpen: channel.id == host.textChannel?.id,
                        isLow: isLow,
                        onTap: () => host.open(channel),
                      ),
                    ),
                  if (hasMore) Flexible(child: AllChannels(host: host)),
                ],
              );
            },
          ),
        ),
      ],
    ),
  );
}

/// One of the four buttons of the call, as a key of an old keyboard.
class _Key extends StatelessWidget {
  const _Key(this.control);

  final CallControl control;

  @override
  Widget build(BuildContext context) {
    final (
      :icon,
      :text,
      command: _,
      :label,
      :isOn,
      :isLeave,
      :isTaken,
      :onTap,
    ) = control;
    final (back, edge) = isLeave
        ? (PowerLook.keyLeave, PowerLook.keyLeaveEdge)
        : isOn
        ? (PowerLook.keyOn, PowerLook.keyOnEdge)
        : (PowerLook.key, PowerLook.keyEdge);
    final ink = isTaken
        ? PowerLook.desk.listDanger
        : onTap == null
        ? PowerLook.desk.listText
        : PowerLook.plate;
    return FilledButton(
      style: FilledButton.styleFrom(
        backgroundColor: back,
        foregroundColor: ink,
        disabledBackgroundColor: Colors.transparent,
        disabledForegroundColor: ink,
        minimumSize: const Size(112, 64),
        padding: const EdgeInsets.fromLTRB(14, 6, 14, 12),
        shape: _KeyShape(onTap == null ? PowerLook.plasticEdge : edge),
      ),
      onPressed: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 2,
        children: [
          isTaken
              ? TakenIcon(icon, size: 20, colour: ink)
              : Icon(icon, size: 20, color: ink),
          Text(
            text,
            semanticsLabel: label,
            maxLines: 1,
            style: PowerLook.label.copyWith(fontSize: 17, color: ink),
          ),
        ],
      ),
    );
  }
}

/// A key with a thicker edge at its front.
class _KeyShape extends RoundedRectangleBorder {
  const _KeyShape(this.edge)
    : super(borderRadius: const BorderRadius.all(Radius.circular(7)));

  final Color edge;

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    canvas
      ..save()
      ..clipPath(getOuterPath(rect))
      ..drawRect(
        Rect.fromLTRB(rect.left, rect.bottom - 7, rect.right, rect.bottom),
        Paint()..color = edge,
      )
      ..restore();
  }

  @override
  RoundedRectangleBorder copyWith({
    BorderSide? side,
    BorderRadiusGeometry? borderRadius,
  }) => this;
}

/// Day or night over the street, and nothing else.
class LightSwitch extends StatelessWidget {
  const LightSwitch({
    super.key,
    required this.look,
    required this.onTap,
    this.isSmall = false,
    this.hasWord = true,
  });

  final StreetLook look;
  final VoidCallback onTap;
  final bool isSmall;

  /// Whether it says what it is now, beside the picture of that.
  final bool hasWord;

  @override
  Widget build(BuildContext context) {
    final isNight = look == StreetLook.night;
    final ink = isSmall ? PowerLook.paper : PowerLook.plate;
    final spoken = isNight
        ? 'Night outside. Change to day'
        : 'Day outside. Change to night';
    final icon = Icon(
      isNight ? Icons.dark_mode_outlined : Icons.light_mode_outlined,
      size: 20,
      color: ink,
    );
    if (!hasWord) {
      return IconButton(onPressed: onTap, tooltip: spoken, icon: icon);
    }
    return TextButton.icon(
      style: TextButton.styleFrom(
        backgroundColor: isSmall ? null : PowerLook.key,
        minimumSize: Size(48, isSmall ? 40 : 56),
        padding: EdgeInsets.symmetric(horizontal: isSmall ? 12 : 18),
      ),
      onPressed: onTap,
      icon: icon,
      label: Text(
        isNight ? 'Night' : 'Day',
        semanticsLabel: spoken,
        style: PowerLook.label.copyWith(fontSize: 16, color: ink),
      ),
    );
  }
}

class _Monitor extends StatelessWidget {
  const _Monitor(
    this.channel, {
    required this.isOpen,
    required this.isLow,
    required this.onTap,
  });

  final Channel channel;
  final bool isOpen;

  /// Whether there is only room for the name and the number beside it.
  final bool isLow;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isFresh = channel.unread > 0;
    final ink = isOpen || isFresh ? PowerLook.paper : PowerLook.glow;
    final style = PowerLook.label.copyWith(
      fontSize: 16,
      color: ink,
      backgroundColor: isFresh ? PowerLook.plate : null,
    );
    return Semantics(
      button: true,
      selected: isOpen,
      child: Padding(
        padding: const EdgeInsets.only(right: 8),
        child: Material(
          type: MaterialType.transparency,
          child: Ink(
            decoration: monitorCase(),
            padding: isLow
                ? const EdgeInsets.all(5)
                : const EdgeInsets.fromLTRB(8, 8, 8, 16),
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(8),
              child: Ink(
                decoration: BoxDecoration(
                  color: isOpen ? PowerLook.glassOpen : PowerLook.glass,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: _glass(
                  isFresh,
                  isLow
                      ? Center(child: _name(unreadName(channel), style))
                      : Column(
                          children: [
                            ExcludeSemantics(
                              child: Text(
                                isFresh
                                    ? channel.unread > 99
                                          ? '99+'
                                          : '${channel.unread}'
                                    : isOpen
                                    ? '>_'
                                    : '',
                                maxLines: 1,
                                style: style.copyWith(
                                  fontSize: 34,
                                  height: 1.1,
                                ),
                              ),
                            ),
                            _name(channel.name, style),
                          ],
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _name(String words, TextStyle style) => Tooltip(
    message: channel.name,
    excludeFromSemantics: true,
    child: Text(
      words,
      semanticsLabel: spokenName(channel),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    ),
  );

  /// Whoever has something new gets the noise of an empty channel behind the words.
  Widget _glass(bool isFresh, Widget words) => Stack(
    alignment: Alignment.center,
    children: [
      if (isFresh)
        Positioned.fill(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: const RepaintBoundary(
              child: CustomPaint(painter: StaticPainter()),
            ),
          ),
        ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
        child: words,
      ),
    ],
  );
}

/// The computer under the desk, whose fan turns while someone talks.
class _Machine extends StatelessWidget {
  const _Machine(this.time);

  final ValueNotifier<double> time;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Container(
      width: 112,
      height: 84,
      padding: const EdgeInsets.all(9),
      decoration: monitorCase(radius: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          SizedBox.square(
            dimension: 60,
            child: Drifting(
              time: time,
              turn: (time) => time * 1.3,
              child: const CustomPaint(painter: FanPainter()),
            ),
          ),
          Container(
            width: 18,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: PowerLook.plasticEdge, width: 2),
              gradient: const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  PowerLook.tubeEmpty,
                  PowerLook.tubeEmpty,
                  PowerLook.tubeFull,
                  PowerLook.tubeFull,
                ],
                stops: [0, 0.2, 0.2, 1],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
