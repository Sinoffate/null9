import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'drawings.dart';
import 'grim_colours.dart';
import 'parts.dart';
import 'repairs.dart';

/// A phone held sideways, where a game has little height.
bool _isLow(BuildContext context) => MediaQuery.sizeOf(context).height < 480;

/// Shows [game] in the size that it is drawn for. The keyboard begins in it.
class RepairGame extends StatefulWidget {
  const RepairGame(this.game, {super.key, required this.isOver});

  final Repair game;

  /// Whether someone else does it now, or it is done.
  final bool isOver;

  @override
  State<RepairGame> createState() => _RepairGameState();
}

class _RepairGameState extends State<RepairGame> {
  final _first = FocusNode();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _first.requestFocus();
    });
  }

  @override
  void dispose() {
    _first.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.game,
    builder: (context, _) => switch (widget.game) {
      final OrganTune game => _Organ(game, _first, isOver: widget.isOver),
      final BloodPipes game => _Pipes(game, _first),
      final RatHunt game => _Rats(game, _first, isOver: widget.isOver),
      final PressureValve game => _Valve(game, _first, isOver: widget.isOver),
      final FuseBox game => _Fuses(game, _first),
    },
  );
}

/// A skull for each thing to do, which glows once that is done.
class _Score extends StatelessWidget {
  const _Score(this.done, {required this.of, required this.what});

  final int done;
  final int of;
  final String what;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '$done of $of $what',
    child: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 14,
      children: [
        for (var n = 0; n < of; n++)
          DrawnPicture(
            skull,
            width: of > 3 ? 32 : 44,
            colour: n < done
                ? const Color(0xFFFF7A2A)
                : const Color(0xFF3A3028),
          ),
      ],
    ),
  );
}

class _Organ extends StatefulWidget {
  const _Organ(this.game, this.first, {required this.isOver});

  final OrganTune game;
  final FocusNode first;
  final bool isOver;

  @override
  State<_Organ> createState() => _OrganState();
}

class _OrganState extends State<_Organ> {
  Timer? _timer;

  /// The pipe that glows.
  int? _lit;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(milliseconds: 700), _listen);
  }

  @override
  void didUpdateWidget(_Organ old) {
    super.didUpdateWidget(old);
    if (!widget.isOver) return;
    _timer?.cancel();
    _lit = null;
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _listen() {
    widget.game.listen();
    _play(0);
  }

  void _play(int note) {
    final tune = widget.game.tune;
    if (note == tune.length) return widget.game.yourTurn();
    setState(() => _lit = tune[note]);
    _timer = Timer(const Duration(milliseconds: 560), () {
      setState(() => _lit = null);
      _timer = Timer(const Duration(milliseconds: 220), () => _play(note + 1));
    });
  }

  void _press(int pipe) {
    if (widget.game.isPlaying) return;
    _timer?.cancel();
    if (!widget.game.press(pipe)) {
      setState(() => _lit = null);
      _timer = Timer(const Duration(milliseconds: 1200), _listen);
      return;
    }
    if (widget.game.isDone) return;
    setState(() => _lit = pipe);
    _timer = Timer(
      const Duration(milliseconds: 300),
      () => setState(() => _lit = null),
    );
  }

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.end,
    spacing: 12,
    children: [
      for (var pipe = 0; pipe < OrganTune.pipes; pipe++)
        SizedBox(
          width: 84,
          height: 300 - pipe * 30,
          child: GrimTap(
            focusNode: pipe == 0 ? widget.first : null,
            label: 'Pipe ${OrganTune.names[pipe]}',
            onTap: () => _press(pipe),
            child: Sprung(
              value: _lit == pipe ? 1 : 0,
              builder: (context, glow) => CustomPaint(
                painter: _PipePainter(glow.clamp(0, 1)),
                child: Align(
                  alignment: const Alignment(0, 0.9),
                  child: Text(
                    OrganTune.names[pipe],
                    style: GrimFonts.titleStyle(
                      28,
                      color: _lit == pipe
                          ? GrimColours.black
                          : const Color(0xFFF3E6C4),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
    ],
  );
}

class _PipePainter extends CustomPainter {
  const _PipePainter(this.glow);

  final double glow;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final pipe = RRect.fromRectAndCorners(
      rect,
      topLeft: Radius.circular(size.width / 2),
      topRight: Radius.circular(size.width / 2),
      bottomLeft: const Radius.circular(6),
      bottomRight: const Radius.circular(6),
    );
    canvas
      ..drawRRect(pipe, Paint()..color = GrimColours.black)
      ..drawRRect(
        pipe.deflate(3),
        Paint()
          ..shader = LinearGradient(
            colors: [
              Color.lerp(
                const Color(0xFF6E5C39),
                const Color(0xFFFFB35C),
                glow,
              )!,
              Color.lerp(
                const Color(0xFF2C2114),
                const Color(0xFFE0602A),
                glow,
              )!,
            ],
          ).createShader(rect),
      )
      ..drawOval(
        Rect.fromCenter(
          center: Offset(size.width / 2, size.height - 74),
          width: 40,
          height: 14,
        ),
        Paint()..color = GrimColours.black,
      );
  }

  @override
  bool shouldRepaint(_PipePainter old) => old.glow != glow;
}

class _Pipes extends StatelessWidget {
  const _Pipes(this.game, this.first);

  final BloodPipes game;
  final FocusNode first;

  static const _side = 98.0, _gap = 4.0;

  Widget _word(String text, int row) => Padding(
    padding: EdgeInsets.only(top: row * (_side + _gap) + 30),
    child: SizedBox(
      width: 56,
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: GrimFonts.textStyle(17, color: const Color(0xFFFF8A6B)),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final wet = game.wet;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _word('Blood in', 0),
        Column(
          spacing: _gap,
          children: [
            for (var row = 0; row < BloodPipes.down; row++)
              Row(
                spacing: _gap,
                children: [
                  for (var column = 0; column < BloodPipes.across; column++)
                    _tile(row, column, wet),
                ],
              ),
          ],
        ),
        _word('Blood out', BloodPipes.down - 1),
      ],
    );
  }

  Widget _tile(int row, int column, Set<int> wet) {
    final at = row * BloodPipes.across + column;
    final isWet = wet.contains(at);
    return SizedBox.square(
      dimension: _side,
      child: GrimTap(
        focusNode: at == 0 ? first : null,
        label:
            'Pipe, row ${row + 1} column ${column + 1}'
            '${isWet ? ', has blood' : ''}',
        onTap: () => game.turn(at),
        child: Sprung(
          value: game.turns[at] * 1.0,
          builder: (context, turns) => CustomPaint(
            painter: _TilePainter(BloodPipes.kinds[at], turns, isWet: isWet),
          ),
        ),
      ),
    );
  }
}

class _TilePainter extends CustomPainter {
  const _TilePainter(this.kind, this.turns, {required this.isWet});

  final PipeKind kind;
  final double turns;
  final bool isWet;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final far = size.width / 2;
    canvas
      ..drawRect(rect, Paint()..color = GrimColours.black)
      ..drawRect(rect.deflate(2), Paint()..color = const Color(0xFF221A15))
      ..clipRect(rect.deflate(2))
      ..translate(far, far)
      ..rotate(turns * pi / 2);
    final path = Path()..moveTo(-far, 0);
    switch (kind) {
      case PipeKind.straight:
        path.lineTo(far, 0);
      case PipeKind.bend:
        path
          ..lineTo(0, 0)
          ..lineTo(0, far);
      case PipeKind.branch:
        path
          ..lineTo(far, 0)
          ..moveTo(0, 0)
          ..lineTo(0, far);
    }
    for (final (colour, width) in [
      (GrimColours.black, 32.0),
      (const Color(0xFF7D6A4B), 26.0),
      (isWet ? const Color(0xFFC22A1F) : const Color(0xFF1A1410), 16.0),
    ]) {
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = colour
          ..strokeWidth = width,
      );
    }
  }

  @override
  bool shouldRepaint(_TilePainter old) =>
      old.kind != kind || old.turns != turns || old.isWet != isWet;
}

class _Rats extends StatefulWidget {
  const _Rats(this.game, this.first, {required this.isOver});

  final RatHunt game;
  final FocusNode first;
  final bool isOver;

  @override
  State<_Rats> createState() => _RatsState();
}

class _RatsState extends State<_Rats> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (widget.game.isStill) return;
    _timer = Timer.periodic(
      const Duration(milliseconds: 1150),
      (_) => widget.game.hop(),
    );
  }

  @override
  void didUpdateWidget(_Rats old) {
    super.didUpdateWidget(old);
    if (widget.isOver) _timer?.cancel();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Widget _head(Drawing drawing, {required bool isUp}) => Positioned(
    left: 30,
    bottom: 4,
    child: Sprung(
      value: isUp ? 0 : 1,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
      builder: (context, down) => Transform.translate(
        offset: Offset(0, 90 * down),
        child: DrawnPicture(drawing, width: 80),
      ),
    ),
  );

  Widget _hole(int hole) {
    final game = widget.game;
    final hasRat = hole == game.rat && !game.isDone;
    final hasDuck = hole == game.duck && !game.isDone;
    return SizedBox(
      width: 140,
      height: 104,
      child: GrimTap(
        focusNode: hole == 0 ? widget.first : null,
        label:
            'Hole ${hole + 1}, ${hasRat
                ? 'rat'
                : hasDuck
                ? 'the duck'
                : 'empty'}',
        onTap: () => game.bonk(hole),
        child: ClipRect(
          child: CustomPaint(
            painter: const _HolePainter(),
            child: Stack(
              children: [
                _head(rat, isUp: hasRat),
                _head(duck, isUp: hasDuck),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    spacing: 10,
    children: [
      for (var row = 0; row < 3; row++)
        Row(
          spacing: 10,
          children: [
            for (var column = 0; column < 3; column++) _hole(row * 3 + column),
          ],
        ),
      _Score(widget.game.bonked, of: RatHunt.rats, what: 'bonked'),
    ],
  );
}

class _HolePainter extends CustomPainter {
  const _HolePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas
      ..drawRect(rect, Paint()..color = GrimColours.black)
      ..drawRect(rect.deflate(2), Paint()..color = const Color(0xFF2A1F18))
      ..drawOval(
        Rect.fromCenter(
          center: Offset(size.width / 2, size.height * 0.76),
          width: size.width * 0.8,
          height: size.height * 0.55,
        ),
        Paint()..color = GrimColours.black,
      );
  }

  @override
  bool shouldRepaint(_HolePainter old) => false;
}

class _Valve extends StatefulWidget {
  const _Valve(this.game, this.first, {required this.isOver});

  final PressureValve game;
  final FocusNode first;
  final bool isOver;

  @override
  State<_Valve> createState() => _ValveState();
}

class _ValveState extends State<_Valve> with SingleTickerProviderStateMixin {
  late final _swing = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1700),
  );
  late final _needle = CurvedAnimation(parent: _swing, curve: Curves.easeInOut);
  bool _isStill = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _isStill = MediaQuery.disableAnimationsOf(context);
    _move();
  }

  @override
  void didUpdateWidget(_Valve old) {
    super.didUpdateWidget(old);
    _move();
  }

  void _move() {
    if (_isStill || widget.isOver) return _swing.stop();
    if (!_swing.isAnimating) unawaited(_swing.repeat(reverse: true));
  }

  @override
  void dispose() {
    _needle.dispose();
    _swing.dispose();
    super.dispose();
  }

  /// Without movement it waits on the green, for whoever wants or needs that.
  double get _at {
    if (!_isStill) return _needle.value;
    final (from, to) = widget.game.green;
    return (from + to) / 2;
  }

  @override
  Widget build(BuildContext context) {
    final score = _Score(widget.game.turned, of: 3, what: 'turned');
    final valve = SizedBox(
      width: 260,
      height: 88,
      child: GrimTap(
        focusNode: widget.first,
        onTap: () => widget.game.turn(_at),
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(color: GrimColours.black, width: 4),
            gradient: const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF8F2418), Color(0xFF4F0F0A)],
            ),
          ),
          child: Center(
            child: Text(
              'Turn the valve',
              style: GrimFonts.titleStyle(30, color: const Color(0xFFFFE9B8)),
            ),
          ),
        ),
      ),
    );
    return SizedBox(
      width: 500,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 500,
            height: 82,
            child: RepaintBoundary(
              child: AnimatedBuilder(
                animation: _swing,
                builder: (context, _) =>
                    CustomPaint(painter: _TubePainter(widget.game.green, _at)),
              ),
            ),
          ),
          if (_isLow(context)) ...[
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [score, valve],
            ),
          ] else ...[
            const SizedBox(height: 22),
            score,
            const SizedBox(height: 22),
            valve,
          ],
        ],
      ),
    );
  }
}

class _TubePainter extends CustomPainter {
  const _TubePainter(this.green, this.needle);

  final (double, double) green;
  final double needle;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final tube = RRect.fromRectAndRadius(
      rect,
      Radius.circular(size.height / 2),
    );
    canvas
      ..drawRRect(tube, Paint()..color = GrimColours.rust)
      ..clipRRect(tube.deflate(4))
      ..drawRect(
        rect,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [GrimColours.black, Color(0xFF2C1C12), GrimColours.black],
          ).createShader(rect),
      );
    final zone = Rect.fromLTRB(
      green.$1 * size.width,
      0,
      green.$2 * size.width,
      size.height,
    );
    canvas
      ..save()
      ..clipRect(zone)
      ..drawRect(zone, Paint()..color = const Color(0xFF3C6347));
    final stripe = Paint()
      ..color = const Color(0xFF6FA07C)
      ..strokeWidth = 8;
    for (var x = zone.left - size.height; x < zone.right; x += 23) {
      canvas.drawLine(
        Offset(x, size.height),
        Offset(x + size.height, 0),
        stripe,
      );
    }
    canvas.restore();
    final at = Offset(needle * size.width, 0);
    canvas
      ..drawLine(
        at,
        at.translate(0, size.height),
        Paint()
          ..color = GrimColours.black
          ..strokeWidth = 12,
      )
      ..drawLine(
        at,
        at.translate(0, size.height),
        Paint()
          ..color = GrimColours.ember
          ..strokeWidth = 6,
      );
  }

  @override
  bool shouldRepaint(_TubePainter old) =>
      old.green != green || old.needle != needle;
}

class _Fuses extends StatelessWidget {
  const _Fuses(this.game, this.first);

  final FuseBox game;
  final FocusNode first;

  static const _plug = Size(124, 66);

  /// Narrower on a phone, so that the cords are large enough for a finger.
  static double get _width =>
      defaultTargetPlatform == TargetPlatform.android ? 380 : 500;
  static double _topOf(int row) => 6 + row * 87;

  Widget _part(FuseSign sign, int row, {required bool isCord}) {
    final isConnected = game.connected.contains(sign);
    final isInHand = isCord && game.inHand == sign;
    final name = FuseBox.nameOf(sign);
    return Positioned(
      left: isCord ? 0 : _width - _plug.width,
      top: _topOf(row),
      width: _plug.width + (isCord ? 14 : 0),
      height: _plug.height,
      child: Sprung(
        value: isInHand ? 14 : 0,
        builder: (context, out) => Transform.translate(
          offset: Offset(out, 0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: SizedBox.fromSize(
              size: _plug,
              child: GrimTap(
                focusNode: isCord && row == 0 ? first : null,
                label:
                    '$name ${isCord ? 'cord' : 'socket'}'
                    '${isConnected ? ', connected' : ''}',
                isOn: isCord ? isInHand : null,
                onTap: () => isCord ? game.take(sign) : game.plugInto(sign),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xFF221A15),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      width: 3,
                      color: isInHand
                          ? const Color(0xFFFF7A2A)
                          : isConnected
                          ? GrimColours.rust
                          : GrimColours.black,
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    spacing: 8,
                    children: [
                      DrawnPicture(
                        fuseSigns[sign.index].$1,
                        width: 34,
                        colour: fuseSigns[sign.index].$2,
                      ),
                      Text(name, style: GrimFonts.textStyle(18)),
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

  @override
  Widget build(BuildContext context) => SizedBox(
    width: _width,
    height: 340,
    child: Stack(
      children: [
        Positioned.fill(
          child: CustomPaint(
            painter: _CordsPainter({...game.connected}, game.sockets),
          ),
        ),
        for (final sign in FuseSign.values)
          _part(sign, sign.index, isCord: true),
        for (final (row, sign) in game.sockets.indexed)
          _part(sign, row, isCord: false),
      ],
    ),
  );
}

class _CordsPainter extends CustomPainter {
  const _CordsPainter(this.connected, this.sockets);

  final Set<FuseSign> connected;
  final List<FuseSign> sockets;

  @override
  void paint(Canvas canvas, Size size) {
    const middle = 33.0;
    final from = _Fuses._plug.width, to = size.width - from;
    for (final sign in connected) {
      final a = _Fuses._topOf(sign.index) + middle;
      final b = _Fuses._topOf(sockets.indexOf(sign)) + middle;
      final cord = Path()
        ..moveTo(from, a)
        ..cubicTo(from + 100, a + 60, to - 100, b + 60, to, b);
      for (final (colour, width) in [
        (GrimColours.black, 16.0),
        (fuseSigns[sign.index].$2, 9.0),
      ]) {
        canvas.drawPath(
          cord,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..color = colour
            ..strokeWidth = width,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_CordsPainter old) =>
      old.connected.length != connected.length;
}
