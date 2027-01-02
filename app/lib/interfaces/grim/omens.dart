import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../call/call_service.dart';
import '../../call/encryption_status.dart';
import '../../screens/who_is_here.dart';
import '../../theme/reading.dart';
import '../text_channels.dart';
import 'drawings.dart';
import 'grim_colours.dart';
import 'grim_state.dart';
import 'parts.dart';
import 'still.dart';

/// The name of the engine, and what it is owed.
class NamePlate extends StatelessWidget {
  const NamePlate({super.key});

  @override
  Widget build(BuildContext context) => GrimPanel(
    colour: GrimColours.oxblood,
    padding: const EdgeInsets.fromLTRB(18, 12, 14, 10),
    child: Still(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Grim Engine of Null9',
                    style: GrimFonts.titleStyle(
                      43,
                      weight: 900,
                      height: 0.9,
                      color: const Color(0xFFF3CF78),
                    ),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    'Forged in the ninth year of lag. It hungers.',
                    style: GrimFonts.textStyle(17),
                  ),
                  Row(
                    spacing: 6,
                    children: [
                      Text(
                        'Skulls owed to the engine:',
                        style: GrimFonts.textStyle(17),
                      ),
                      const _SkullCounter(),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 10),
          const DrawnPicture(skull, width: 38, colour: Color(0xFFD8C9A3)),
        ],
      ),
    ),
  );
}

/// Five drums with numbers, which roll to the next one.
class _SkullCounter extends StatelessWidget {
  const _SkullCounter();

  static const _height = 21.0;

  @override
  Widget build(BuildContext context) => ToyBuilder(
    builder: (context, state) {
      final digits = '${state.skulls}'.padLeft(5, '0').split('');
      final style = GrimFonts.textStyle(
        17,
        height: 1,
        color: const Color(0xFFF3CF78),
      );
      return Semantics(
        label: '${state.skulls}',
        excludeSemantics: true,
        child: Row(
          spacing: 1,
          children: [
            for (final digit in digits)
              Container(
                width: 15,
                height: _height,
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.black, Color(0xFF2E2620), Colors.black],
                  ),
                ),
                child: ClipRect(
                  child: Sprung(
                    value: double.parse(digit),
                    duration: const Duration(milliseconds: 600),
                    curve: const Cubic(0.4, 1.4, 0.5, 1),
                    builder: (context, at) => OverflowBox(
                      maxHeight: _height * 10,
                      alignment: Alignment.topCenter,
                      child: Transform.translate(
                        offset: Offset(0, -at * _height),
                        child: Column(
                          children: [
                            for (var n = 0; n < 10; n++)
                              SizedBox(
                                height: _height,
                                child: Center(child: Text('$n', style: style)),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}

typedef _Omen = ({String text, bool isLit, Color light, VoidCallback? onTap});

/// Small windows with a lamp behind them. The first ones tell the truth, and are there
/// first when there is less room.
class Omens extends StatelessWidget {
  const Omens({super.key, this.slides = false});

  /// All of them in one row that slides sideways, for a phone.
  final bool slides;

  static List<_Omen> _all(BuildContext context) {
    final GrimScope(:host, :state) = GrimScope.of(context);
    final session = host.session;
    final call = session.callState.value;
    final isIn = call.phase == CallPhase.inCall;
    final talkers = [
      for (final person in call.people)
        if (person.isTalking && !person.isMuted)
          person.isMe
              ? 'You'
              : switch (session.guestSignOf(person.userId)) {
                  final sign? => '${person.name} (${sign.inText})',
                  null => person.name,
                },
    ];
    final isLive = isIn && call.isMicrophoneOpen && !call.isMuted;
    final encryption = EncryptionStatus.of(call);
    // As loud as the sign in the call bar.
    final encryptionLight = switch (encryption.step) {
      EncryptionStep.encrypted => GrimColours.green,
      EncryptionStep.failing => GrimColours.red,
      EncryptionStep.reconnecting ||
      EncryptionStep.testKey => GrimColours.amber,
      _ => null,
    };
    final news = textChannels(session).where((one) => one.unread > 0).toList();
    final next = news.firstOrNull;
    _Omen joke(String text, bool isLit, Color light) =>
        (text: text, isLit: isLit, light: light, onTap: null);
    return [
      (
        text: switch (talkers) {
          [] => 'Nobody is talking',
          ['You'] => 'You are talking',
          [final one] => '$one is talking',
          _ => '${talkers.length} are talking',
        },
        isLit: talkers.isNotEmpty,
        light: GrimColours.green,
        onTap: session.callChannel == null ? null : host.openCall,
      ),
      (
        text: isLive ? 'Your mic is live' : 'Your mic is shut',
        isLit: isLive,
        light: GrimColours.red,
        onTap: null,
      ),
      (
        text: next == null
            ? 'Nothing is unread'
            : '${next.unread} new in ${next.name}',
        isLit: next != null,
        light: GrimColours.amber,
        onTap: next == null ? null : () => host.open(next),
      ),
      (
        text: session.callChannel == null ? 'No call' : encryption.words,
        isLit: session.callChannel != null && encryptionLight != null,
        light: encryptionLight ?? GrimColours.green,
        onTap: session.callChannel == null
            ? null
            : () => showWhoIsHere(context),
      ),
      joke('Doom', state.isOn('Doom'), GrimColours.red),
      joke('Crows', state.isOn('Crows'), GrimColours.violet),
      joke(
        switch (state.broken.length) {
          0 => 'Nothing is broken yet',
          1 => '1 part broken',
          final count => '$count parts broken',
        },
        state.broken.isNotEmpty,
        GrimColours.red,
      ),
      joke('Duck in session', state.isOn('Duck'), GrimColours.amber),
      joke('Sandwich secure', !state.isOn('Hunger'), GrimColours.green),
      joke('Too many candles', state.snuffed < 3, GrimColours.amber),
      joke('Too few candles', state.snuffed > 0, GrimColours.red),
      joke('Woe', state.skulls.isEven, GrimColours.blue),
      joke('Greater woe', state.skulls.isOdd, GrimColours.violet),
      joke(
        state.isSigned ? 'Writ IX signed' : 'Writ IX unsigned',
        state.isSigned,
        GrimColours.red,
      ),
      joke('The seal holds', state.isSealed, GrimColours.red),
      joke('Rats', state.isOn('Rats'), GrimColours.amber),
      joke('It is watching', state.isOn('Eyes'), GrimColours.amber),
      joke('Hope', false, GrimColours.amber),
      joke('Tuesday', true, GrimColours.blue),
      joke('All is well (lie)', true, GrimColours.violet),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final GrimScope(:host, :state) = GrimScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([
        state,
        host.session,
        host.session.callState,
      ]),
      builder: (context, _) {
        final omens = _all(context);
        if (slides) {
          final width = ReadingScope.room(context, 112);
          return ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            itemCount: omens.length,
            separatorBuilder: (_, _) => const SizedBox(width: 4),
            itemBuilder: (_, n) =>
                SizedBox(width: width, child: _Window(omens[n], state)),
          );
        }
        return LayoutBuilder(
          builder: (context, box) {
            const gap = 4.0;
            final across = min(10, max(2, box.maxWidth ~/ 98));
            final shown = omens.take(across * 2).toList();
            Widget row(Iterable<_Omen> omens) => Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: gap,
                children: [
                  for (final omen in omens)
                    Expanded(child: _Window(omen, state)),
                ],
              ),
            );
            return Column(
              spacing: gap,
              children: [row(shown.take(across)), row(shown.skip(across))],
            );
          },
        );
      },
    );
  }
}

class _Window extends StatelessWidget {
  const _Window(this.omen, this.state);

  final _Omen omen;
  final GrimState state;

  @override
  Widget build(BuildContext context) {
    final (:text, :isLit, :light, :onTap) = omen;
    return GrimTap(
      tooltip: text,
      onTap:
          onTap ??
          () => state.say(
            'That is an omen. It is ${isLit ? 'lit' : 'dark. For now'}.',
          ),
      child: Still(
        child: CustomPaint(
          painter: _WindowPainter(isLit ? light : null),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(7, 9, 7, 5),
            child: Center(
              child: Text(
                text,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: GrimFonts.textStyle(
                  15,
                  weight: 700,
                  height: 1,
                  color: isLit ? GrimColours.black : GrimColours.dust,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WindowPainter extends CustomPainter {
  const _WindowPainter(this.light);

  /// Null while it is dark.
  final Color? light;

  @override
  void paint(Canvas canvas, Size size) {
    final arch = RRect.fromRectAndCorners(
      Offset.zero & size,
      topLeft: Radius.elliptical(size.width * 0.46, 24),
      topRight: Radius.elliptical(size.width * 0.46, 24),
      bottomLeft: const Radius.circular(2),
      bottomRight: const Radius.circular(2),
    );
    canvas
      ..drawRRect(arch, Paint()..color = GrimColours.black)
      ..drawRRect(arch.deflate(3), Paint()..color = GrimColours.brass);
    final glass = arch.deflate(5);
    canvas.drawRRect(glass, Paint()..color = light ?? GrimColours.unlit);
    if (light != null) {
      // Darker only towards the edge, where there are no words.
      canvas.drawRRect(
        glass,
        Paint()
          ..shader = RadialGradient(
            radius: 0.71,
            colors: const [
              Color(0x00200A00),
              Color(0x00200A00),
              Color(0x99200A00),
            ],
            stops: const [0, 0.76, 1],
            transform: FlatGradient(glass.outerRect),
          ).createShader(glass.outerRect),
      );
    }
  }

  @override
  bool shouldRepaint(_WindowPainter old) => old.light != light;
}
